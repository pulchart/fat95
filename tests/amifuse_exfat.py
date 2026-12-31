#!/usr/bin/env python3
"""exFAT images mounted by the built handler: volume name, directory listings, sizes and file contents are compared with the Python oracle in exfat_image.py.

Status: handler-in-the-loop tier. Needs amifuse, exfatprogs and the built handler (make fat95-020).
Run: python3 tests/amifuse_exfat.py"""

import argparse
import contextlib
import os
from pathlib import Path
import struct
import sys
import tempfile
from types import SimpleNamespace
import amifuse.vamos_runner
from amifuse_bridge import RawFatBridge, dirty_memory, escaped, okay
import amifuse_fat_names as names
import exfat_image as ex
from toolchain import ROOT


def payload(size, seed):
    import random

    return random.Random(seed).randbytes(size)


def bridge(image, driver, control="", startup="", dostype=0x46415400):
    """The handler on an exFAT image, mounted with Control startup and control; "n%" for the cases that write names with %."""
    total = image.stat().st_size // 512
    volume = SimpleNamespace(total_sectors=total, fat_bits=0)
    return RawFatBridge(image, driver, volume=volume, startup=startup + control, dostype=dostype)


def dos(b, kind, *args):
    """Send a DOS packet and return (res1, res2)."""
    return b._answer(b.launcher.send_packet(b.state, kind, list(args)), f"packet {kind}")


def bstr(b, text):
    """A BSTR in emulated memory, as a BPTR; text is bytes or a str."""
    data = text if isinstance(text, bytes) else text.encode("latin-1")
    mem = b.vh.alloc.alloc_memory(len(data) + 4, label="bstr")
    b.mem.w_block(mem.addr, bytes([len(data)]) + data + b"\0")
    return mem.addr >> 2


def parse_fib(raw):
    """Protection, date, comment and owner of a FileInfoBlock."""
    prot, size = struct.unpack_from(">I4xI", raw, 116)
    days, mins, ticks = struct.unpack_from(">3I", raw, 132)
    uid, gid = struct.unpack_from(">HH", raw, 224)
    return {
        "prot": prot,
        "size": size,
        "date": (days, mins, ticks),
        "comment": raw[145 : 145 + raw[144]],
        "owner": (uid, gid),
    }


def examine(b, path):
    """ACTION_EXAMINE_OBJECT on a path, parsed with parse_fib."""
    lock, err = b.locate(0, path)
    assert lock, (path, err)
    fib = b.vh.alloc.alloc_memory(260, label="FIB")
    b.mem.w_block(fib.addr, b"\xa5" * 224 + bytes(4) + b"\xa5" * 32)  # Examine() clears the owner
    try:
        res = dos(b, 23, lock, fib.addr >> 2)  # ACTION_EXAMINE_OBJECT
        assert res[0], (path, res)
        return parse_fib(bytes(b.mem.r_block(fib.addr, 260)))
    finally:
        b.free_lock(lock)


def exall(b, path=""):
    """ACTION_EXAMINE_ALL with ED_OWNER on a directory: name -> protection, date, comment, owner."""
    out, error = exall_until(b, path)
    assert error == 232, error  # ERROR_NO_MORE_ENTRIES
    return out


def exall_until(b, path):
    """What exall() lists, and the DOS error that ended the listing."""
    lock, err = b.locate(0, path)
    assert lock or not path, (path, err)
    buf = b.vh.alloc.alloc_memory(8192, label="ExAll")
    control = b.vh.alloc.alloc_memory(16, label="ExAllControl")
    b.mem.w_block(control.addr, bytes(16))
    out = {}
    try:
        while True:
            res = dos(b, 1033, lock, buf.addr, 8192, 7, control.addr)  # ED_OWNER
            entry = buf.addr if b.mem.r32(control.addr) else 0
            while entry:
                name = b.mem.r_cstr(b.mem.r32(entry + 4))
                comment = b.mem.r32(entry + 32)
                assert name not in out, f"{name} listed twice"
                out[name] = {
                    "prot": b.mem.r32(entry + 16),
                    "date": tuple(b.mem.r32(entry + o) for o in (20, 24, 28)),
                    "comment": b.mem.r_cstr(comment).encode("latin-1") if comment else b"",
                    "owner": (b.mem.r16(entry + 36), b.mem.r16(entry + 38)),
                }
                entry = b.mem.r32(entry)
            if not res[0]:
                return out, res[1]
    finally:
        b.vh.alloc.free_memory(buf)
        b.vh.alloc.free_memory(control)
        if lock:
            b.free_lock(lock)


def listing(b, path):
    return {e["name"]: (e["dir_type"] > 0, e["size"]) for e in b.list_dir_path(path)}


def build_tree(image):
    with ex.mkfs(image, 64 * 1024 * 1024, "EXTEST") as v:
        v.add_file("HELLO.TXT", b"hello world\n")
        v.mkdir("sub")
        v.add_file("sub/Long file name with many characters inside.dat", payload(20000, 1))
        v.add_file("frag.bin", payload(4096 * 9, 2), contiguous=False)
        v.add_file("empty.bin", b"")
        v.mkdir("deep")
        v.mkdir("deep/er")
        v.add_file("deep/er/leaf.txt", b"leaf")
        return {path: (e.is_dir, e.size) for path, e in v.walk().items()}


def case_mount_and_read(driver):
    """Label, listing, sizes and contents of contiguous and fragmented files."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "ex.img"
        expected = build_tree(image)
        b = bridge(image, driver)
        try:
            assert b.volume_name() == "EXTEST", b.volume_name()
            for path, (is_dir, size) in expected.items():
                st = b.stat_path("/" + path)
                assert st is not None, path
                assert (st["dir_type"] > 0) == is_dir, (path, st)
                assert is_dir or st["size"] == size, (path, st)
            root = listing(b, "/")
            assert set(root) == {"HELLO.TXT", "sub", "frag.bin", "empty.bin", "deep"}, root
            assert b.read_file("/HELLO.TXT", 100, 0) == b"hello world\n"
            assert b.read_file(
                "/sub/Long file name with many characters inside.dat", 20000, 0
            ) == payload(20000, 1)
            assert b.read_file("/frag.bin", 4096 * 9, 0) == payload(4096 * 9, 2)
            assert b.read_file("/frag.bin", 100, 5000) == payload(4096 * 9, 2)[5000:5100]
            assert b.read_file("/deep/er/leaf.txt", 10, 0) == b"leaf"
        finally:
            b.shutdown_handler()
            b.close()


def case_free_space(driver):
    """DiskInfo free space equals the clusters the allocation bitmap leaves free."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "ex.img"
        build_tree(image)
        with ex.ExFat(image) as v:
            used = v.heap_offset + (v.cluster_count - v.free_clusters()) * v.spc
        b = bridge(image, driver)
        try:
            info = b.get_disk_info()
            assert info["bytes_per_block"] == 512, info
            assert info["num_blocks"] == image.stat().st_size // 512, info
            assert info["num_blocks_used"] == used, (info, used)
        finally:
            b.shutdown_handler()
            b.close()


BIG = 4 * 1024**3 + 100000  # contiguous and chained files of this size
MARKS = [
    (0, b"START--" * 5),
    (2**32 - 100, bytes(range(200))),
    (BIG - 70000, b"MIDDLE" * 20),
    (BIG - 40, b"THE-END-" * 5),
]


def seek(b, handle, offset, mode):
    b.seek_raw(handle, offset, mode)
    assert b.last_reply[3] == 0, (offset, mode, b.last_reply)


def case_large_file(driver):
    """A contiguous and a fragmented file above 4 GiB read correctly across the 2^32 boundary."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "big.img"
        with ex.mkfs(image, 9 * 1024**3, "BIGVOL", cluster_kib=64) as v:
            v.add_file("big.bin", size=BIG, fill=MARKS)
            v.add_file("chain.bin", size=BIG, contiguous=False, spread=1, fill=MARKS)
        b = bridge(image, driver)
        run = b._run_until_replies  # a seek along 32768 chain entries needs many cycles
        b._run_until_replies = lambda *args, **kw: run(
            *args, **{"max_iters": 400, "cycles": 1_000_000, **kw}
        )
        try:
            for name in ("big.bin", "chain.bin"):
                st = b.stat_path("/" + name)
                assert st["size"] == 0xFFFFFFFF, (name, st)
                assert st["num_blocks"] == (-(-BIG // 512) + 127) // 128 * 128, (
                    name,
                    st,
                )  # 64 KiB clusters
                handle, lock = b.open_file("/" + name, os.O_RDONLY)
                assert b.read_handle(handle, 35) == MARKS[0][1], name
                seek(b, handle, 0x7FFFFFFF, -1)
                seek(b, handle, 0x7FFFFFFF, 0)
                seek(b, handle, -98, 0)  # 2^32 - 100
                assert b.read_handle(handle, 200) == MARKS[1][1], name
                seek(b, handle, BIG - 70000 - (2**32 + 100), 0)
                assert b.read_handle(handle, 120) == MARKS[2][1], name
                seek(b, handle, -40, 1)
                assert b.read_handle(handle, 100) == MARKS[3][1], name
                assert b.read_handle(handle, 10) == b"", name
                seek(b, handle, 5, -1)
                assert b.read_handle(handle, 30) == MARKS[0][1][5:35], name
                b.close_file(handle)
                if lock:
                    b.free_lock(lock)
        finally:
            b.shutdown_handler()
            b.close()


def case_seek32(driver):
    """32-bit Seek on a file between 2 and 4 GiB reaches every position as on FAT32; from the beginning it also reaches past 2 GiB of a file over 4 GiB."""
    size = 0xE0000000
    marks = [(0x90000000, b"90MARK"), (0xC0000000, b"C0MARK")]
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "seek.img"
        with ex.mkfs(image, 9 * 1024**3, "SEEK32", cluster_kib=64) as v:
            v.add_file("mid.bin", size=size, fill=marks)
            v.add_file("big.bin", size=BIG, fill=[(0xC0000000, b"C0MARK")])
        b = bridge(image, driver)
        try:
            handle, lock = b.open_file("/mid.bin", os.O_RDONLY)
            seek(b, handle, 0xC0000000, -1)
            assert b.read_handle(handle, 6) == b"C0MARK"
            seek(b, handle, 0x10000000, -1)
            seek(b, handle, 0x80000000, 0)
            assert b.read_handle(handle, 6) == b"90MARK"
            seek(b, handle, -(size - 0xC0000000), 1)
            assert b.read_handle(handle, 6) == b"C0MARK"
            b.seek_raw(handle, 0xF0000000, -1)
            assert b.last_reply[3] == 219, b.last_reply
            done(b, handle, lock)
            handle, lock = b.open_file("/big.bin", os.O_RDONLY)
            seek(b, handle, 0xC0000000, -1)
            assert b.read_handle(handle, 6) == b"C0MARK"
            done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()


def case_cluster_sizes(driver):
    """Clusters of 128 KiB and 512 KiB and 4096-byte sectors mount, list and read."""
    for kib, sector in ((128, None), (512, None), (32, 4096)):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "ex.img"
            with ex.mkfs(
                image, 1024 * 1024 * 1024, "CLUSTERS", cluster_kib=kib, sector=sector
            ) as v:
                size = v.cluster_size * 3 + 123
                v.add_file("A.BIN", payload(size, 3))
                v.add_file("B.BIN", payload(size, 4), contiguous=False)
                v.mkdir("dir")
                v.add_file("dir/C.BIN", payload(size, 5))
            b = bridge(image, driver)
            try:
                assert b.volume_name() == "CLUSTERS", (kib, b.volume_name())
                assert listing(b, "/") == {
                    "A.BIN": (False, size),
                    "B.BIN": (False, size),
                    "dir": (True, 0),
                }, kib
                for name, seed in (("/A.BIN", 3), ("/B.BIN", 4), ("/dir/C.BIN", 5)):
                    assert b.read_file(name, size, 0) == payload(size, seed), (kib, name)
                    assert (
                        b.read_file(name, 50, size - 77)
                        == payload(size, seed)[size - 77 : size - 27]
                    ), (kib, name)
            finally:
                b.shutdown_handler()
                b.close()


def case_far_fat(driver):
    """A FAT that starts above 64K blocks mounts, and a fragmented file reads through it."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "far.img"
        with ex.mkfs(image, 512 * 1024 * 1024, "FARFAT", cluster_kib=32, boundary_mib=64) as v:
            assert v.fat_offset > 0xFFFF, v.fat_offset
            v.add_file("F.BIN", payload(300000, 6), contiguous=False)
        b = bridge(image, driver)
        try:
            assert b.volume_name() == "FARFAT", b.volume_name()
            assert b.read_file("/F.BIN", 300000, 0) == payload(300000, 6)
        finally:
            b.shutdown_handler()
            b.close()


def reopen(b, path, flags=os.O_RDWR):
    handle, lock = b.open_file(path, flags)
    return handle, lock


def done(b, handle, lock):
    b.close_file(handle)
    if lock:
        b.free_lock(lock)


def volume_clean(image):
    """VolumeDirty (bit 1 of the volume flags) is clear."""
    with open(image, "rb") as f:
        return not f.read(512)[106] & 2


def case_modify_existing(driver):
    """Overwrite, append and truncate on chained and contiguous files; fsck.exfat accepts the result."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "rw.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "RWTEST") as v:
            size = v.cluster_size * 3 + 123
            v.add_file("CHAIN.BIN", payload(size, 11), contiguous=False)
            v.add_file("FLAT.BIN", payload(size, 12))
            v.add_file("CUT.BIN", payload(size, 13))
        want = {
            "CHAIN.BIN": bytearray(payload(size, 11)),
            "FLAT.BIN": bytearray(payload(size, 12)),
            "CUT.BIN": bytearray(payload(size, 13)),
        }
        b = bridge(image, driver)
        try:
            for name in ("CHAIN.BIN", "FLAT.BIN"):
                handle, lock = reopen(b, "/" + name)
                patch = payload(100, 21)
                assert b.write_handle_at(handle, 5000, patch) == (100, 0)
                want[name][5000:5100] = patch
                extra = payload(20000, 22)
                assert b.write_handle_at(handle, size, extra) == (20000, 0)
                want[name] += extra
                done(b, handle, lock)
            handle, lock = reopen(b, "/CUT.BIN")
            assert b.set_handle_size(handle, 5000) == 5000
            del want["CUT.BIN"][5000:]
            done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        assert volume_clean(image)
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name, data in want.items():
                assert tree[name].size == len(data), (name, tree[name].size, len(data))
                assert v.read_file(tree[name]) == bytes(data), name
            assert not tree["FLAT.BIN"].contiguous


def case_rewrite_contiguous(driver):
    """A contiguous file rewritten from empty, through MODE_NEWFILE or a cut to 0, gets a FAT chain when it grows into a free hole; fsck.exfat accepts the result."""
    for how in ("newfile", "cut"):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "rc.img"
            with ex.mkfs(image, 64 * 1024 * 1024, "RCTEST") as v:
                size = v.cluster_size * 3
                v.add_file("HOLE.BIN", payload(v.cluster_size, 31))
                v.add_file("KEEP.BIN", payload(v.cluster_size, 32))
                v.add_file("FLAT.BIN", payload(size, 33))
            data = payload(size - 77, 34)
            b = bridge(image, driver)
            try:
                okay(b.delete_object(0, "HOLE.BIN"))
                if how == "newfile":
                    handle, lock = b.open_file("/FLAT.BIN", os.O_WRONLY | os.O_TRUNC)
                else:
                    handle, lock = reopen(b, "/FLAT.BIN")
                    assert b.set_handle_size(handle, 0) == 0
                assert b.write_raw(handle, data) == len(data)
                done(b, handle, lock)
            finally:
                b.shutdown_handler()
                b.close()
            check_tree(image, {"KEEP.BIN": payload(v.cluster_size, 32), "FLAT.BIN": data})


def check_tree(image, want):
    """The image holds exactly these files (path -> bytes) and directories (path -> None)."""
    ok, report = ex.fsck(image)
    assert ok, report
    assert volume_clean(image)
    with ex.ExFat(image) as v:
        tree = v.walk()
        assert set(tree) == set(want), sorted(set(tree) ^ set(want))
        for path, data in want.items():
            if data is None:
                assert tree[path].is_dir, path
            else:
                assert v.read_file(tree[path]) == data, path
                assert tree[path].size == len(data), path


def case_create_delete(driver):
    """Create, rename, move and delete files and directories; the dir grows and reuses free entries."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "cd.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "CDTEST") as v:
            v.add_file("A.TXT", b"old file")
            v.mkdir("sub")
        want = {"A.TXT": b"old file", "sub": None}
        longname = "A long file name for the multi entry test case.dat"
        b = bridge(image, driver)
        try:
            b.put("/new.txt", b"hello" * 100)
            want["new.txt"] = b"hello" * 100
            b.put("/" + longname, payload(30000, 31))
            want[longname] = payload(30000, 31)
            b.free_lock(okay(b.create_dir(0, "NewDir")))
            want["NewDir"] = None
            b.put("/NewDir/inner.bin", payload(70000, 32))
            want["NewDir/inner.bin"] = payload(70000, 32)
            okay(
                b.rename_object(0, "new.txt", 0, "renamed name that is longer than the old one.txt")
            )
            want["renamed name that is longer than the old one.txt"] = want.pop("new.txt")
            okay(b.rename_object(0, "A.TXT", 0, "NewDir/moved.txt"))
            want["NewDir/moved.txt"] = want.pop("A.TXT")
            okay(b.delete_object(0, "sub"))
            del want["sub"]
            b.free_lock(okay(b.create_dir(0, "many")))
            want["many"] = None
            for i in range(200):
                b.put(f"/many/file{i:03}.txt", f"n{i}".encode())
                want[f"many/file{i:03}.txt"] = f"n{i}".encode()
            for i in range(0, 200, 2):
                okay(b.delete_object(0, f"many/file{i:03}.txt"))
                del want[f"many/file{i:03}.txt"]
            for i in range(50):
                b.put(f"/many/again-{i:03}-with-a-longer-name.txt", f"a{i}".encode())
                want[f"many/again-{i:03}-with-a-longer-name.txt"] = f"a{i}".encode()
            okay(b.delete_object(0, longname))
            del want[longname]
            assert b.delete_object(0, "NewDir") == (0, 216)  # not empty
            b.flush_volume()
            info = b.get_disk_info()
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)
        with ex.ExFat(image) as v:
            used = v.heap_offset + (v.cluster_count - v.free_clusters()) * v.spc
        assert info["num_blocks_used"] == used, (info, used)


def case_unmapped_names(driver):
    """Names outside the character set show as unique %-escapes that open, create, rename and delete the right object; nothing is renamed to '_'."""
    names = {
        "\u0100.txt": b"a macron",
        "\u0102.txt": b"a breve",
        "\u0416.txt": b"zhe",
        "\U0001f600.txt": b"smile",
        "_.txt": b"real underscore",
        "Aa.txt": b"ascii",
    }
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "un.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "UNTEST") as v:
            for name, data in names.items():
                v.add_file(name, data)
        b = bridge(image, driver, "n%")
        try:
            shown = sorted(e["name"] for e in b.list_dir_path("/"))
            assert shown == sorted(escaped(n) for n in names), shown
            for name, data in names.items():
                assert b.read_file("/" + escaped(name), 100, 0) == data, name
            assert b.read_file("/%90m.txt", 100, 0) == b"zhe"  # digits are case blind
            b.put("/" + escaped("\u0102.txt"), b"changed")
            names["\u0102.txt"] = b"changed"
            b.put("/" + escaped("\u0416-new.txt"), b"new zhe")
            names["\u0416-new.txt"] = b"new zhe"
            b.put("/" + escaped("x\U0001f680y.bin"), b"rocket")
            names["x\U0001f680y.bin"] = b"rocket"
            b.put("/_.txt", b"underscore again")
            names["_.txt"] = b"underscore again"
            okay(b.rename_object(0, escaped("\u0416.txt"), 0, "plain.txt"))
            names["plain.txt"] = names.pop("\u0416.txt")
            okay(b.rename_object(0, "Aa.txt", 0, escaped("\u03b1\u2013.txt")))
            names["\u03b1\u2013.txt"] = names.pop("Aa.txt")
            okay(b.delete_object(0, escaped("\u0100.txt")))
            del names["\u0100.txt"]
            b.flush_volume()
            shown = sorted(e["name"] for e in b.list_dir_path("/"))
            assert shown == sorted(escaped(n) for n in names), shown
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, names)


def case_escape_modes(driver):
    """The default ^ escapes open and create names outside the character set; Control -n shows them as _, the file takes writes and MODE_NEWFILE under that name and keeps its name, and a typed ^880 is plain text."""
    names = {"\u0416-two.txt": b"zhe", "^880 caret.txt": b"caret"}
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "modes.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "MODES") as v:
            for name, data in names.items():
                v.add_file(name, data)
        b = bridge(image, driver)
        try:
            shown = sorted(e["name"] for e in b.list_dir_path("/"))
            assert shown == sorted(escaped(n, "^") for n in names), shown
            assert b.read_file("/^90M-TWO.txt", 100, 0) == b"zhe"
            b.put("/^880 new.txt", b"new")
            names["\u0100 new.txt"] = b"new"
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        b = bridge(image, driver, "-n")
        try:
            shown = sorted(e["name"] for e in b.list_dir_path("/"))
            assert shown == sorted(["_-two.txt", "^880 caret.txt", "_ new.txt"]), shown
            handle, lock = b.open_file("/_-two.txt", os.O_RDWR)
            try:
                assert b.write_raw(handle, b"ZHE") == 3
            finally:
                b.close_file(handle)
                if lock:
                    b.free_lock(lock)
            names["\u0416-two.txt"] = b"ZHE"
            b.put("/_ new.txt", b"rewritten")  # MODE_NEWFILE keeps the name entries
            names["\u0100 new.txt"] = b"rewritten"
            b.put("/^881 typed.txt", b"typed")
            names["^881 typed.txt"] = b"typed"
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, names)


def case_work_names(driver):
    """Directories, edits in place, literal % names, the 104-byte limit, case beyond ASCII and attributes with escaped names; a remount lists the same tree."""
    start = {
        "\u0416-move.txt": b"move me",
        "\u0416-data.bin": bytes(range(256)) * 12,
        "\u0416-attr.txt": b"attributes",
        "100% done.txt": b"hundred",
        "%ZZ name.txt": b"zz",
        "%8 short.txt": b"eight",
        "a%%b long.txt": b"two percent",
        "%880 only ascii.txt": b"ascii percent",
        "a" * 100 + "\u0416": b"fits",
    } | names.CASE_START
    want = dict(start)
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "work.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "WORK") as v:
            for name, data in start.items():
                v.add_file(name, data)
        b = bridge(image, driver, "n%")
        try:
            assert names.shown_tree(b) == names.as_shown(want)
            names.edit_in_place(b, want, "\u0416-data.bin")
            names.directories(b, want)
            names.literal_percent(b, want)
            names.name_limit(b, want)
            names.case_blind(b, want)
            names.attributes(b, "\u0416-attr.txt", exfat=True)
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        b = bridge(image, driver, "n%")
        try:
            assert names.shown_tree(b) == names.as_shown(want)
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)
        _days, minutes, ticks = names.STAMP
        with ex.ExFat(image) as v:
            entry = v.walk()["\u0416-attr.txt"]
            assert entry.attrs & 1, entry.attrs
            assert entry.mtime & 0xFFFF == (
                minutes // 60 << 11 | minutes % 60 << 5 | ticks // 100
            ), hex(entry.mtime)


def case_percent_names(driver):
    """%880.txt with a literal % and \u0100.txt list as %%880.txt and %880.txt and open their own file; %% creates and renames literal names."""
    start = names.percent_start(".txt")
    want = dict(start)
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "pct.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "PCT") as v:
            for name, data in start.items():
                v.add_file(name, data)
        b = bridge(image, driver, "n%")
        try:
            names.percent_pairs(b, want, ".txt")
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        b = bridge(image, driver, "n%")
        try:
            assert names.shown_tree(b) == names.as_shown(want)
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)


def case_forbidden_names(driver):
    """Create, mkdir and rename refuse names with characters exFAT does not allow (error 210); an existing such name still opens and renames to a valid one."""
    bad = ['a"b', "a*b", "a<b", "a>b", "a?b", "a\\b", "a|b", "a\x01b", "a\x1fb"]
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "fb.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "FBTEST") as v:
            v.add_file("HELLO.TXT", b"hello")
            v.add_file("old<name.txt", b"from elsewhere")
        b = bridge(image, driver)
        try:
            for name in bad:
                opened, err = b.open_file_reply("/" + name, os.O_WRONLY | os.O_CREAT)
                assert opened is None and err == 210, (name, opened, err)
                assert b.create_dir(0, name) == (0, 210), name
                assert b.rename_object(0, "HELLO.TXT", 0, name) == (0, 210), name
            assert b.read_file("/old<name.txt", 100, 0) == b"from elsewhere"
            okay(b.rename_object(0, "old<name.txt", 0, "new name.txt"))
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, {"HELLO.TXT": b"hello", "new name.txt": b"from elsewhere"})


def case_long_name_hidden(driver):
    """A name above 104 bytes with its escapes is not listed and stays on the disk untouched."""
    want = {"a" * 101 + "\u0416": b"too long", "fits long.txt": b"fits"}
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "long.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "LONG") as v:
            for name, data in want.items():
                v.add_file(name, data)
        b = bridge(image, driver)
        try:
            assert [e["name"] for e in b.list_dir_path("/")] == ["fits long.txt"]
            b.put("/new.txt", b"new")
            want["new.txt"] = b"new"
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)


def case_write_across_4gib(driver):
    """Appending to files near 4 GiB crosses the boundary: chained and contiguous."""
    start = 4 * 1024**3 - 100000
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "w4g.img"
        with ex.mkfs(image, 9 * 1024**3, "W4G", cluster_kib=64) as v:
            v.add_file("chain.bin", size=start, contiguous=False, spread=1)
            v.add_file("flat.bin", size=start)
        extra = payload(200000, 41)
        b = bridge(image, driver)
        run = b._run_until_replies
        b._run_until_replies = lambda *args, **kw: run(
            *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
        )
        try:
            for name in ("chain.bin", "flat.bin"):
                handle, lock = reopen(b, "/" + name)
                seek(b, handle, 0, 1)  # end of file
                assert b.write_raw(handle, extra) == len(extra), name
                done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name in ("chain.bin", "flat.bin"):
                assert tree[name].size == start + len(extra), (name, tree[name].size)
                assert v.read_file(tree[name], start, len(extra)) == extra, name


CH = 256 * 1024  # write size: several clusters per request


def case_write_ends_on_4gib(driver):
    """Sequential writes that end exactly on 2^32 keep the chain: chained and contiguous."""
    start = 4 * 1024**3 - 3 * CH
    chunks = [payload(CH, 50 + i) for i in range(8)]
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "w4e.img"
        with ex.mkfs(image, 9 * 1024**3, "W4E", cluster_kib=32) as v:
            v.add_file("chain.bin", size=start, contiguous=False, spread=1)
            v.add_file("flat.bin", size=start)
        b = bridge(image, driver)
        run = b._run_until_replies
        b._run_until_replies = lambda *args, **kw: run(
            *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
        )
        try:
            for name in ("chain.bin", "flat.bin"):
                handle, lock = reopen(b, "/" + name)
                seek(b, handle, 0, 1)  # end of file
                for chunk in chunks:
                    assert b.write_raw(handle, chunk) == len(chunk), name
                done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name in ("chain.bin", "flat.bin"):
                assert tree[name].size == start + 8 * CH, (name, tree[name].size)
                assert v.read_file(tree[name], start, 8 * CH) == b"".join(chunks), name


def case_new_lock_after_big_file(driver):
    """A file written on dirty memory keeps its chain: the append state of a new lock starts clean."""
    with dirty_memory(), tempfile.TemporaryDirectory() as d:
        image = Path(d) / "nl.img"
        with ex.mkfs(image, 9 * 1024**3, "NL", cluster_kib=32) as v:
            v.add_file("big.bin", size=4 * 1024**3 + 100000)
        chunks = [payload(65536, 70 + i) for i in range(6)]
        b = bridge(image, driver)
        run = b._run_until_replies
        b._run_until_replies = lambda *args, **kw: run(
            *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
        )
        try:
            handle, lock = reopen(b, "/big.bin")
            seek(b, handle, 0, 1)  # end of file
            assert b.write_raw(handle, b"tail") == 4
            done(b, handle, lock)
            handle, lock = b.open_file("/new.bin", os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
            for chunk in chunks:
                assert b.write_raw(handle, chunk) == len(chunk)
            done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            entry = v.walk()["new.bin"]
            assert entry.size == 6 * 65536, entry.size
            assert v.read_file(entry, 0, entry.size) == b"".join(chunks)


def bitmap_image(image, layout):
    """Image of 4 KiB clusters filled as layout says: ('use', n) in a file, ('free', n) left free, ('fill', n) all but n; returns the free clusters and the blocks in use."""
    with ex.mkfs(image, 64 * 1024 * 1024, "BMAP", cluster_kib=4) as v:
        holes = []
        for i, (kind, n) in enumerate(layout):
            if kind == "use":
                v.add_file(f"F{i}.bin", size=n * v.cluster_size)
            elif kind == "free":
                holes += v.allocate(n)
            else:
                v.add_file(f"F{i}.bin", size=(v.free_clusters() - n) * v.cluster_size)
        for cluster in holes:
            v.bit_set(cluster, False)
        free = [c for c in range(2, v.cluster_count + 2) if not v.bit_get(c)]
        return free, v.heap_offset + (v.cluster_count - len(free)) * v.spc


def check_bitmap(driver, layout, clusters):
    """The handler counts the free clusters and a new file takes the first free ones in order."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "bm.img"
        free, used = bitmap_image(image, layout)
        data = payload(clusters * 4096, 80)
        b = bridge(image, driver)
        try:
            assert b.get_disk_info()["num_blocks_used"] == used
            handle, lock = b.open_file("/new.bin", os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
            for i in range(0, len(data), 65536):
                piece = data[i : i + 65536]
                assert b.write_raw(handle, piece) == len(piece)
            done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            entry = v.walk()["new.bin"]
            assert entry.size == len(data), entry.size
            assert v.chain(entry.first, entry.size, entry.contiguous) == free[:clusters]
            assert v.read_file(entry, 0, entry.size) == data


def case_bitmap_gaps(driver):
    """Free runs between long used runs, not aligned to bytes or longwords, are counted and allocated in order."""
    check_bitmap(
        driver, [("use", 21), ("free", 3), ("use", 300), ("free", 1), ("use", 37), ("free", 70)], 34
    )


def case_bitmap_nearly_full(driver):
    """A volume with free clusters only at both ends is counted and allocated in order."""
    check_bitmap(driver, [("free", 2), ("fill", 5)], 7)


def packet64(b, kind, handle, high=0, low=0, mode=0):
    """Send an OS4 64-bit packet (8001-8004) and decode the answer."""
    launcher = b.launcher
    small, launcher._pkt_size = launcher._pkt_size, 64
    pkt, _ = launcher.send_packet(b.state, kind, [])
    launcher._pkt_size = small
    xfh = b.mem.r32(handle + 36) if handle else 0xDEAD
    for offset, value in ((32, xfh), (40, high), (44, low), (48, mode)):
        b.mem.w32(pkt + offset, value)
    b._run_until_replies()
    r32 = b.mem.r32
    return {
        "res0": r32(pkt + 12),
        "res2": r32(pkt + 16),
        "res1": r32(pkt + 24) << 32 | r32(pkt + 28),
    }


TRUE64, FALSE64, MINUS1 = 0xFFFFFFFFFFFFFFFF, 0, 0xFFFFFFFFFFFFFFFF


def case_packets64(driver):
    """The 64-bit packets seek, query and resize a file larger than 4 GiB."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "p64.img"
        with ex.mkfs(image, 9 * 1024**3, "P64", cluster_kib=64) as v:
            v.add_file("big.bin", size=BIG, fill=MARKS)
        b = bridge(image, driver)
        run = b._run_until_replies
        b._run_until_replies = lambda *args, **kw: run(
            *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
        )
        try:
            handle, lock = reopen(b, "/big.bin")
            r = packet64(b, 8004, handle)
            assert r == {"res0": 0xFFFFFFFD, "res2": 0, "res1": BIG}, r
            r = packet64(b, 8001, handle, 1, 0, 0xFFFFFFFF)  # to 2^32 from the beginning
            assert r["res1"] == TRUE64 and r["res2"] == 0, r
            assert packet64(b, 8002, handle)["res1"] == 2**32
            assert b.read_handle(handle, 100) == bytes(range(100, 200))
            assert packet64(b, 8002, handle)["res1"] == 2**32 + 100
            r = packet64(
                b, 8001, handle, 0xFFFFFFFF, (2**32 - 40) & 0xFFFFFFFF, 1
            )  # 40 before the end
            assert r["res1"] == TRUE64, r
            assert b.read_handle(handle, 100) == MARKS[3][1]
            r = packet64(b, 8001, handle, 2, 0, 0xFFFFFFFF)  # behind the end
            assert (r["res1"], r["res2"]) == (FALSE64, 219), r
            assert packet64(b, 8002, 0)["res2"] == 211
            r = packet64(b, 8003, handle, 1, 50, 0xFFFFFFFF)  # cut to 2^32 + 50
            assert r["res1"] == TRUE64, r
            assert packet64(b, 8004, handle)["res1"] == 2**32 + 50
            r = packet64(b, 8003, handle, 1, 200000, 0xFFFFFFFF)  # grow again
            assert r["res1"] == TRUE64, r
            assert packet64(b, 8004, handle)["res1"] == 2**32 + 200000
            done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            entry = v.walk()["big.bin"]
            assert entry.size == 2**32 + 200000, entry.size
            assert v.read_file(entry, 0, 35) == MARKS[0][1]
            assert v.read_file(entry, 2**32 - 100, 200)[:100] == MARKS[1][1][:100]


BLK = 4096
SPOTS = [
    BLK,
    2**32 - BLK,
    2**32 - BLK // 2,
    2**32,
    2**32 + BLK,
    BIG - BLK,
]  # 4096 and 2^32 + 4096 must not alias


def stamped(offset, size):
    """Every 8 bytes hold their own file offset, so a wrapped read shows at once."""
    import struct

    return b"".join(struct.pack(">Q", offset + i) for i in range(0, size, 8))


def seek64(b, handle, position):
    r = packet64(b, 8001, handle, position >> 32, position & 0xFFFFFFFF, 0xFFFFFFFF)
    assert r["res1"] == TRUE64 and r["res2"] == 0, (position, r)


def case_stamped_offsets(driver):
    """Blocks stamped with their offset around 2^32 survive an overwrite, a remount and the end of file."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "stamp.img"
        with ex.mkfs(image, 9 * 1024**3, "STAMP", cluster_kib=64) as v:
            v.add_file("chain.bin", size=BIG, contiguous=False, spread=1)
            v.add_file("flat.bin", size=BIG)

        def session(check):
            b = bridge(image, driver)
            run = b._run_until_replies
            b._run_until_replies = lambda *args, **kw: run(
                *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
            )
            try:
                for name in ("chain.bin", "flat.bin"):
                    handle, lock = reopen(b, "/" + name)
                    check(b, handle, name)
                    done(b, handle, lock)
            finally:
                b.shutdown_handler()
                b.close()

        def write(b, handle, name):
            for spot in SPOTS:
                seek64(b, handle, spot)
                assert b.write_raw(handle, stamped(spot, BLK)) == BLK, (name, spot)
            for spot in SPOTS:
                seek64(b, handle, spot)
                assert b.read_handle(handle, BLK) == stamped(spot, BLK), (name, spot)

        def reread(b, handle, name):
            for spot in reversed(SPOTS):
                seek64(b, handle, spot)
                assert b.read_handle(handle, BLK) == stamped(spot, BLK), (name, spot)
            seek64(b, handle, BIG - BLK // 2)
            assert b.read_handle(handle, BLK) == stamped(BIG - BLK // 2, BLK // 2), (
                name
            )  # short read at the end
            assert b.read_handle(handle, BLK) == b"", name

        session(write)
        session(reread)
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name in ("chain.bin", "flat.bin"):
                assert tree[name].size == BIG, (name, tree[name].size)
                for spot in SPOTS:
                    assert v.read_file(tree[name], spot, BLK) == stamped(spot, BLK), (name, spot)
                assert v.read_file(tree[name], 2**31, BLK) == bytes(BLK), (
                    name
                )  # nothing else was written


def case_relabel(driver):
    """Relabeling replaces the volume label entry; the boot sector stays untouched."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "rl.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "OLDNAME") as v:
            v.add_file("A.TXT", b"x")
        with open(image, "rb") as f:
            boot = f.read(512)
        b = bridge(image, driver)
        try:
            for name in ("NEWLABEL", "SHORT"):
                _, bname = b._alloc_bstr(name)
                b.launcher.send_packet(b.state, 9, [bname])
                reply = b._run_until_replies()[-1]
                assert reply[2] != 0, (name, reply)
            assert b.volume_name() in ("SHORT", "NEWLABEL", "OLDNAME"), b.volume_name()
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with open(image, "rb") as f:
            after = f.read(512)
        assert (
            after[:106] == boot[:106]
            and after[108:112] == boot[108:112]
            and after[113:] == boot[113:]
        ), "boot sector changed"
        assert after[112] == 0xFF, after[112]  # PercentInUse: not maintained
        with ex.ExFat(image) as v:
            assert v.label == "SHORT", v.label
            assert "A.TXT" in v.walk()


DOSTYPE_EXFAT = 0x45584600  # EXF\0


def format_exfat(image, driver, name="FMTEXFAT", dostype=DOSTYPE_EXFAT):
    """Inhibit, format with DosType EXF\\0 (or dostype) and release the volume."""
    b = bridge(image, driver)
    try:
        b.launcher.send_inhibit(b.state, True)
        b._run_until_replies()
        _, bname = b.launcher.alloc_bstr(name, label="FormatVolName")
        b.launcher.send_format(b.state, bname, dostype)
        reply = b._run_until_replies(max_iters=4000, cycles=2_000_000)[-1]
        assert reply[2] != 0, f"format failed: {reply[2:]}"
        b.launcher.send_inhibit(b.state, False)
        b._run_until_replies()
        return b
    except BaseException:
        b.close()
        raise


def disk_type(b):
    """id_DiskType from ACTION_DISK_INFO."""
    info = b.vh.alloc.alloc_memory(36, label="InfoData")
    b.mem.w_block(info.addr, bytes(36))
    b.launcher.send_disk_info(b.state, info.addr)
    assert b._run_until_replies()[-1][2] != 0, b.last_reply
    return b.mem.r32(info.addr + 24).to_bytes(4, "big")


def case_exfat_off(driver):
    """exFAT mounts by default with either DosType; under Control -e an exFAT volume is no DOS disk and Format with DosType EXF fails with 236, not implemented, and writes nothing."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "off.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "OFF") as v:
            v.add_file("A.TXT", b"x")
        exf = DOSTYPE_EXFAT
        for startup, dostype, want in (
            ("", 0x46415400, b"DOS\0"),
            ("-e", 0x46415400, b"NDOS"),
            ("-e+e", 0x46415400, b"DOS\0"),
            ("", exf, b"DOS\0"),
            ("-e", exf, b"NDOS"),
        ):
            b = bridge(image, driver, startup=startup, dostype=dostype)
            try:
                assert disk_type(b) == want, (startup, hex(dostype), disk_type(b))
            finally:
                b.shutdown_handler()
                b.close()
        blank = Path(d) / "blank.img"
        blank.write_bytes(bytes(8 * 1024 * 1024))
        b = bridge(blank, driver, startup="-e")
        try:
            b.launcher.send_inhibit(b.state, True)
            b._run_until_replies()
            _, bname = b.launcher.alloc_bstr("NOEXFAT", label="FormatVolName")
            b.launcher.send_format(b.state, bname, DOSTYPE_EXFAT)
            reply = b._run_until_replies(max_iters=4000, cycles=2_000_000)[-1]
            assert reply[2:4] == (0, 236), reply
            b.launcher.send_inhibit(b.state, False)
            b._run_until_replies()
        finally:
            b.shutdown_handler()
            b.close()
        assert blank.read_bytes() == bytes(8 * 1024 * 1024)


def case_unlabelled(driver):
    """A volume formatted without a label mounts under the serial-number name and can be labelled."""
    import re

    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "nl.img"
        with ex.mkfs(image, 64 * 1024 * 1024) as v:
            v.add_file("A.TXT", b"x")
        b = bridge(image, driver)
        try:
            assert re.fullmatch("[0-9A-F]{4}-[0-9A-F]{4}", b.volume_name()), repr(b.volume_name())
            _, bname = b._alloc_bstr("NAMED")
            b.launcher.send_packet(b.state, 9, [bname])
            reply = b._run_until_replies()[-1]
            assert reply[2] != 0, reply
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            assert v.label == "NAMED", v.label


def case_format(driver):
    """ACTION_FORMAT with DosType EXF writes a volume that fsck.exfat accepts and the handler uses."""
    for size, kib in ((8 * 1024 * 1024, 4), (64 * 1024 * 1024, 4), (600 * 1024 * 1024, 32)):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "fmt.img"
            with image.open("wb") as f:
                f.truncate(size)
            b = format_exfat(image, driver)
            try:
                assert b.volume_name() == "FMTEXFAT", b.volume_name()
                b.put("/hello.txt", b"hello after format")
                b.free_lock(okay(b.create_dir(0, "dir")))
                b.put("/dir/file.bin", payload(100000, 51))
            finally:
                b.shutdown_handler()
                b.close()
            check_tree(
                image,
                {
                    "hello.txt": b"hello after format",
                    "dir": None,
                    "dir/file.bin": payload(100000, 51),
                },
            )
            with ex.ExFat(image) as v:
                assert v.label == "FMTEXFAT", v.label
                assert v.cluster_size == kib * 1024, (size, v.cluster_size)
                assert v.upcase[ord("a")] == ord("A") and v.upcase[0xE9] == 0xC9
                assert (
                    v.upcase[0x3B1] == 0x391
                    and v.upcase[0x430] == 0x410
                    and v.upcase[0x101] == 0x100
                )


def case_format_dostypes(driver):
    """Every EXF\\<n> DosType formats exFAT, as the mountlist of a partition passes it, and FAT\\<n> formats FAT."""
    for dostype, oem in (
        (0x45584601, b"EXFAT   "),
        (0x455846FF, b"EXFAT   "),
        (0x46415401, b"FAT95   "),
    ):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "dt.img"
            with image.open("wb") as f:
                f.truncate(64 * 1024 * 1024)
            b = format_exfat(image, driver, dostype=dostype)
            b.shutdown_handler()
            b.close()
            assert image.read_bytes()[3:11] == oem, (hex(dostype), image.read_bytes()[3:11])
            if oem == b"EXFAT   ":
                ok, report = ex.fsck(image)
                assert ok, report


def case_write_sector_sizes(driver):
    """Read, create, write and delete on volumes with 512, 1024, 2048 and 4096-byte sectors."""
    for sector in (512, 1024, 2048, 4096):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "ws.img"
            with ex.mkfs(image, 256 * 1024 * 1024, "WS", cluster_kib=16, sector=sector) as v:
                v.add_file("old.bin", payload(50000, 61), contiguous=False)
            want = {"old.bin": payload(50000, 61)}
            b = bridge(image, driver)
            try:
                assert b.read_file("/old.bin", 50000, 0) == want["old.bin"], sector
                b.put("/new.bin", payload(70000, 62))
                want["new.bin"] = payload(70000, 62)
                b.free_lock(okay(b.create_dir(0, "sub")))
                want["sub"] = None
                for i in range(40):
                    b.put(f"/sub/f{i}.txt", f"{sector} {i}".encode())
                    want[f"sub/f{i}.txt"] = f"{sector} {i}".encode()
                okay(b.delete_object(0, "old.bin"))
                del want["old.bin"]
            finally:
                b.shutdown_handler()
                b.close()
            check_tree(image, want)


def case_disk_full(driver):
    """A full volume reports disk full, keeps its files and works again after a delete."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "full.img"
        with ex.mkfs(image, 8 * 1024 * 1024, "FULL") as v:
            v.add_file("keep.bin", payload(30000, 71))
            free = v.free_clusters() * v.cluster_size
        want = {"keep.bin": payload(30000, 71)}
        b = bridge(image, driver)
        try:
            opened = b.open_file("/fill.bin", os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
            handle, lock = opened
            written = 0
            chunk = payload(65536, 72)
            while True:
                count = b.write_raw(handle, chunk)
                written += count
                if count < len(chunk):
                    break
            assert b.last_reply[3] == 221, b.last_reply  # disk full
            assert free - 65536 <= written <= free, (written, free)
            done(b, handle, lock)
            want["fill.bin"] = (chunk * (written // len(chunk) + 1))[:written]
            okay(b.delete_object(0, "keep.bin"))
            del want["keep.bin"]
            b.put("/after.bin", payload(20000, 73))
            want["after.bin"] = payload(20000, 73)
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)


def case_attributes(driver):
    """Protection bits and dates reach the directory entry."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "attr.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "ATTR") as v:
            v.add_file("A.TXT", b"attributes")
        b = bridge(image, driver)
        try:
            _, name = b._alloc_bstr("A.TXT")
            b.launcher.send_packet(
                b.state, 21, [0, 0, name, 5]
            )  # ACTION_SET_PROTECT: no write, no delete
            reply = b._run_until_replies()[-1]
            assert reply[2] != 0, reply
            stamp = b.vh.alloc.alloc_memory(12, label="stamp")
            for offset, value in (
                (0, 17000),
                (4, 60 * 13 + 7),
                (8, 50 * 21),
            ):  # days, minutes, ticks
                b.mem.w32(stamp.addr + offset, value)
            b.launcher.send_packet(b.state, 34, [0, 0, name, stamp.addr])  # ACTION_SET_DATE
            reply = b._run_until_replies()[-1]
            assert reply[2] != 0, reply
            assert b.stat_path("/A.TXT")["protection"] & 5 == 5
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            entry = v.walk()["A.TXT"]
            assert entry.attrs & 1, entry.attrs
            assert entry.mtime >> 16 > 0 and entry.mtime & 0xFFFF == (
                13 << 11 | 7 << 5 | 21 // 2
            ), hex(entry.mtime)


def case_ticks(driver):
    """The change time keeps its ticks through LastModified10msIncrement; both 10 ms increments survive other changes and a rename."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "ticks.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "TICKS") as v:
            v.add_file("T.TXT", b"ticks")
            v.add_file("C.TXT", b"kept", ten_ms=(123, 45))
        b = bridge(image, driver)
        try:
            stamp = b.vh.alloc.alloc_memory(12, label="stamp")
            for offset, value in ((0, 17000), (4, 60 * 13 + 7), (8, 50 * 21 + 37)):
                b.mem.w32(stamp.addr + offset, value)
            okay(dos(b, 34, 0, 0, bstr(b, "T.TXT"), stamp.addr))  # ACTION_SET_DATE
            assert examine(b, "T.TXT")["date"] == (17000, 60 * 13 + 7, 50 * 21 + 37)
            assert exall(b)["T.TXT"]["date"] == (17000, 60 * 13 + 7, 50 * 21 + 37)
            okay(dos(b, 21, 0, 0, bstr(b, "C.TXT"), 5))  # ACTION_SET_PROTECT
            assert examine(b, "C.TXT")["date"][2] % 100 == 45 // 2
            okay(b.rename_object(0, "T.TXT", 0, "Renamed.TXT"))
            b.put("/NEW.TXT", b"new")
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            renamed = tree["Renamed.TXT"]
            assert renamed.mtime & 0xFFFF == (13 << 11 | 7 << 5 | 21 // 2), hex(renamed.mtime)
            assert renamed.ten_ms[1] == 2 * 37 + 100, renamed.ten_ms
            assert tree["C.TXT"].ten_ms == (123, 45), tree["C.TXT"].ten_ms
            assert max(tree["NEW.TXT"].ten_ms) <= 199, tree["NEW.TXT"].ten_ms


def case_erase(driver):
    """!erase zeroes the free clusters and keeps the files; !scandisk, !file and !dir are refused."""
    keep = payload(30000, 7)
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "erase.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "ERASE") as v:
            v.add_file("KEEP.BIN", keep)
            v.mkdir("sub")
            v.add_file("sub/two.bin", payload(70000, 8), contiguous=False)
            free = [c for c in range(2, v.cluster_count + 2) if not v.bit_get(c)]
            for c in free:
                v.write_cluster(c, b"\xdd" * v.cluster_size)
        b = bridge(image, driver)
        run = b._run_until_replies
        b._run_until_replies = lambda *args, **kw: run(
            *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
        )
        try:
            _, name = b._alloc_bstr("KEEP.BIN")
            for command in ("!scandisk", "!file", "!dir", "!erase"):
                _, text = b._alloc_bstr(command)
                b.launcher.send_packet(b.state, 28, [0, 0, name, text])  # ACTION_SET_COMMENT
                reply = b._run_until_replies()[-1]
                if command != "!erase":
                    assert reply[2] == 0, (
                        command,
                        reply,
                    )  # refused; the result of !erase itself is not defined
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            assert v.read_file(tree["KEEP.BIN"], 0, len(keep)) == keep
            assert v.read_file(tree["sub/two.bin"], 0, 70000) == payload(70000, 8)
            assert not tree["KEEP.BIN"].is_dir and tree["sub"].is_dir
            assert all(v.read_cluster(c) == bytes(v.cluster_size) for c in free)


def case_contiguous_dir(driver):
    """A multi-cluster contiguous directory grows: the FAT chain appears and the size is rewritten."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "cdir.img"
        want = {"big": None}
        with ex.mkfs(image, 64 * 1024 * 1024, "CDIR") as v:
            v.mkdir("big", clusters=2, contiguous=True)
            for i in range(30):
                v.add_file(f"big/pre{i:02}.txt", f"p{i}".encode())
                want[f"big/pre{i:02}.txt"] = f"p{i}".encode()
        b = bridge(image, driver)
        try:
            assert len(listing(b, "/big")) == 30
            for i in range(120):
                b.put(f"/big/add{i:03}-a-name-of-some-length.txt", f"a{i}".encode())
                want[f"big/add{i:03}-a-name-of-some-length.txt"] = f"a{i}".encode()
            assert len(listing(b, "/big")) == 150
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)
        with ex.ExFat(image) as v:
            assert v.walk()["big"].size > 2 * v.cluster_size


def case_rename_dir(driver):
    """A directory with content is renamed and moved."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "rn.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "RENAME") as v:
            v.mkdir("src")
            v.add_file("src/one.txt", b"one")
            v.mkdir("src/inner")
            v.add_file("src/inner/two.txt", b"two" * 5000, contiguous=False)
            v.mkdir("dst")
        b = bridge(image, driver)
        try:
            okay(b.rename_object(0, "src", 0, "renamed-source-directory"))
            okay(b.rename_object(0, "renamed-source-directory", 0, "dst/moved"))
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(
            image,
            {
                "dst": None,
                "dst/moved": None,
                "dst/moved/one.txt": b"one",
                "dst/moved/inner": None,
                "dst/moved/inner/two.txt": b"two" * 5000,
            },
        )


def vendor_extension(seed):
    """A Vendor Extension entry (0xE0): GUID and vendor data, no clusters."""
    return bytes([0xE0, 0]) + payload(30, seed)


def vendor_allocation(seed, flags, first, length):
    """A Vendor Allocation entry (0xE1) owning clusters from first; flags 3 = without FAT chain."""
    return bytes([0xE1, flags]) + payload(18, seed) + struct.pack("<IQ", first, length)


def case_vendor_entries(driver):
    """Rename, move and an overwrite with MODE_NEWFILE keep vendor entries byte for byte; delete frees vendor allocations with and without FAT chain; a rename that needs more than 18 secondary entries is refused (error 210)."""
    from itertools import pairwise

    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vendor.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VENDOR") as v:
            cs = v.cluster_size
            v.mkdir("sub")
            v.add_file("KEEP.BIN", payload(cs * 2, 90), contiguous=False)
            v.add_file("FULL.BIN", b"full", extras=[vendor_extension(93)] * 16)
            baseline = v.free_clusters()
            chain = v.allocate(3, contiguous=False, spread=2)
            for a, b_ in pairwise(chain):
                v.fat_set(a, b_)
            v.fat_set(chain[-1], ex.EOC)
            run = v.allocate(2)
            keep = v.walk()["KEEP.BIN"]
            for c, target in zip(run, v.chain(keep.first, keep.size), strict=True):
                v.fat_set(c, target)  # undefined for a run: a delete must not follow it
            chained = [vendor_extension(94), vendor_allocation(95, 1, chain[0], 3 * cs)]
            contiguous = [vendor_allocation(96, 3, run[0], 2 * cs - 100), vendor_extension(97)]
            v.add_file("CHAINED.BIN", b"chained", extras=chained)
            v.add_file("RUN.BIN", b"run", extras=contiguous)
            before = v.free_clusters()
        ok, report = ex.fsck(image)
        assert ok, report
        longer = "a longer name for the chained file with vendor entries.bin"
        b = bridge(image, driver)
        try:
            okay(b.rename_object(0, "CHAINED.BIN", 0, longer))
            okay(b.rename_object(0, "RUN.BIN", 0, "sub/RUN.BIN"))
            assert b.rename_object(0, "FULL.BIN", 0, "FULL file name.BIN") == (0, 210)
            handle, lock = b.open_file("/sub/RUN.BIN", os.O_WRONLY | os.O_TRUNC)
            assert b.write_raw(handle, b"overwritten") == len(b"overwritten")
            done(b, handle, lock)
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            assert tree[longer].extras == tuple(chained), tree[longer]
            assert tree["sub/RUN.BIN"].extras == tuple(contiguous), tree["sub/RUN.BIN"]
            assert v.read_file(tree["sub/RUN.BIN"]) == b"overwritten"
            assert len(tree["FULL.BIN"].extras) == 16, tree["FULL.BIN"]
            assert v.free_clusters() == before, (v.free_clusters(), before)
        b = bridge(image, driver)
        try:
            okay(b.delete_object(0, longer))
            okay(b.delete_object(0, "sub/RUN.BIN"))
            okay(b.delete_object(0, "FULL.BIN"))
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, {"sub": None, "KEEP.BIN": payload(cs * 2, 90)})
        with ex.ExFat(image) as v:
            assert v.free_clusters() == baseline + 1, (v.free_clusters(), baseline)


FAT95_GUID = bytes.fromhex(
    "ee05fcc46d19944da76eeb80c43987df"
)  # c4fc05ee-196d-4d94-a76e-eb80c43987df


def own_entries(entry):
    """fat95's own entries of an Entry: kind -> VendorDefined bytes behind the kind."""
    out = {}
    for raw in entry.extras:
        if raw[0] == 0xE0 and raw[1] == 0 and raw[2:18] == FAT95_GUID:
            assert raw[18] not in out, entry
            out[raw[18]] = raw[19:]
    return out


def own_entry(kind, data):
    """One of fat95's own entries, for images built in Python."""
    return bytes([0xE0, 0]) + FAT95_GUID + bytes([kind]) + data.ljust(13, b"\0")


def comment_of(entry):
    """The comment fat95's own entries of an Entry hold."""
    own = own_entries(entry)
    length = own[0][8]
    return b"".join(own[k] for k in sorted(own) if k)[:length]


def case_amiga_meta(driver):
    """Protection bits, comments and owners the attributes cannot hold go to fat95's own vendor extension entries and come back through Examine and ExAll; they go away again with the need; the set grows into free entries; entries of others stay; MODE_NEWFILE starts anew."""
    long_comment = bytes(range(0x30, 0x30 + 79))
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "meta.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "META") as v:
            for name in ("PLAIN.TXT", "P.TXT", "W.TXT", "D.TXT", "C.TXT", "O.TXT", "NEWFILE.TXT"):
                v.add_file(name, name.encode())
            v.add_file("GROW.TXT", b"grow")
            v.add_file("NEXT.TXT", b"next")  # right behind GROW.TXT
            v.add_file("V.TXT", b"v", extras=[vendor_extension(98)])
            v.add_file("FULL.BIN", b"full", extras=[vendor_extension(99)] * 16)
            v.add_file("Ж name.txt", b"zhe")
            v.mkdir("DIR")
            # a comment that misses its second part, an entry that owns clusters
            v.add_file(
                "BAD.TXT",
                b"bad",
                extras=[
                    own_entry(0, struct.pack("<IHHB", 0x40, 0, 0, 20)),
                    own_entry(1, b"thirteen byte"),
                    bytes([0xE0, 1]) + FAT95_GUID + bytes(14),
                ],
            )
            plain = v.walk()["PLAIN.TXT"].raw
            grow = v.walk()["GROW.TXT"].set_pos
            free = v.free_clusters()
        b = bridge(image, driver)
        try:
            okay(dos(b, 21, 0, 0, bstr(b, "PLAIN.TXT"), 0x10))  # ACTION_SET_PROTECT
            okay(dos(b, 21, 0, 0, bstr(b, "P.TXT"), 0x40))  # script bit
            okay(dos(b, 21, 0, 0, bstr(b, "W.TXT"), 0x04))  # no writing, deleting allowed
            okay(dos(b, 28, 0, 0, bstr(b, "C.TXT"), bstr(b, "Hello Amiga comment")))
            okay(dos(b, 1036, 0, 0, bstr(b, "O.TXT"), 1234 << 16 | 567))  # ACTION_SET_OWNER
            okay(dos(b, 28, 0, 0, bstr(b, "DIR"), bstr(b, "!hello is no command")))
            assert dos(b, 28, 0, 0, bstr(b, "C.TXT"), bstr(b, b"x" * 80)) == (0, 220)
            assert dos(b, 28, 0, 0, bstr(b, "FULL.BIN"), bstr(b, "no room")) == (0, 220)
            okay(dos(b, 21, 0, 0, bstr(b, "FULL.BIN"), 0x40))  # attributes only
            okay(dos(b, 28, 0, 0, bstr(b, "V.TXT"), bstr(b, "beside another")))
            okay(dos(b, 28, 0, 0, bstr(b, "GROW.TXT"), bstr(b, long_comment)))
            okay(dos(b, 21, 0, 0, bstr(b, "GROW.TXT"), 0x0A))  # r and e off
            assert b.read_file("/GROW.TXT", 10, 0) == b"grow"
            for path, prot, comment, owner in (
                ("PLAIN.TXT", 0x10, b"", (0, 0)),
                ("P.TXT", 0x40, b"", (0, 0)),
                ("W.TXT", 0x04, b"", (0, 0)),
                ("C.TXT", 0, b"Hello Amiga comment", (0, 0)),
                ("O.TXT", 0, b"", (1234, 567)),
                ("DIR", 0x10, b"!hello is no command", (0, 0)),  # archived
                ("FULL.BIN", 0, b"", (0, 0)),
                ("V.TXT", 0, b"beside another", (0, 0)),
                ("GROW.TXT", 0x0A, long_comment, (0, 0)),
                ("BAD.TXT", 0x40, b"", (0, 0)),
            ):
                info = examine(b, path)
                assert (info["prot"], info["comment"], info["owner"]) == (prot, comment, owner), (
                    path,
                    info,
                )
                listed = exall(b)[path]
                assert (listed["prot"], listed["comment"], listed["owner"]) == (
                    prot,
                    comment,
                    owner,
                ), (path, listed)
            handle, lock = b.open_file("/W.TXT", os.O_WRONLY)
            try:
                assert b._write_packets(handle, b"x")[1] == 223  # the w bit refuses
            finally:
                done(b, handle, lock)
            assert not b.open_file("/W.TXT", os.O_WRONLY | os.O_TRUNC)  # MODE_NEWFILE too
            okay(dos(b, 21, 0, 0, bstr(b, "D.TXT"), 0x01))  # no deleting, writing allowed
            handle, lock = b.open_file("/D.TXT", os.O_WRONLY)
            try:
                assert b.write_raw(handle, b"D") == 1
            finally:
                done(b, handle, lock)
            assert b.delete_object(0, "D.TXT") == (0, 222)
            assert dos(b, 4202)[0]  # the packets behind ACTION_SET_OWNER still answer
            assert dos(b, 1037) == (0, 209)
            okay(b.rename_object(0, "C.TXT", 0, "DIR/C renamed.TXT"))
            handle, lock = b.open_file("/NEWFILE.TXT", os.O_WRONLY)
            done(b, handle, lock)
            okay(dos(b, 21, 0, 0, bstr(b, "NEWFILE.TXT"), 0x40))
            b.put("/NEWFILE.TXT", b"new file")  # MODE_NEWFILE
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            assert tree["PLAIN.TXT"].extras == ()
            assert own_entries(tree["P.TXT"])[0][:4] == struct.pack("<I", 0x40)
            assert tree["W.TXT"].attrs & 1, tree["W.TXT"]  # read only for others
            assert comment_of(tree["DIR/C renamed.TXT"]) == b"Hello Amiga comment"
            assert own_entries(tree["O.TXT"])[0][4:8] == struct.pack("<HH", 1234, 567)
            assert tree["FULL.BIN"].extras == (vendor_extension(99),) * 16
            assert tree["V.TXT"].extras[0] == vendor_extension(98)
            assert comment_of(tree["V.TXT"]) == b"beside another"
            assert comment_of(tree["GROW.TXT"]) == long_comment
            assert tree["GROW.TXT"].set_pos != grow, grow  # moved to free entries
            assert v.read_file(tree["NEXT.TXT"]) == b"next"
            assert tree["NEWFILE.TXT"].extras == (), tree["NEWFILE.TXT"]
            assert v.read_file(tree["NEWFILE.TXT"]) == b"new file"
        b = bridge(image, driver, "-n")
        try:
            assert examine(b, "DIR/C renamed.TXT")["comment"] == b"Hello Amiga comment"
            assert examine(b, "GROW.TXT")["comment"] == long_comment
            okay(dos(b, 28, 0, 0, bstr(b, "_ name.txt"), bstr(b, "under -n")))
            okay(dos(b, 21, 0, 0, bstr(b, "PLAIN.TXT"), 0))
            okay(dos(b, 21, 0, 0, bstr(b, "P.TXT"), 0))
            okay(dos(b, 1036, 0, 0, bstr(b, "O.TXT"), 0))
            okay(dos(b, 28, 0, 0, bstr(b, "V.TXT"), 0))
            okay(dos(b, 28, 0, 0, bstr(b, "GROW.TXT"), bstr(b, "")))
            okay(dos(b, 21, 0, 0, bstr(b, "GROW.TXT"), 0))
            okay(b.delete_object(0, "DIR/C renamed.TXT"))
            okay(b.delete_object(0, "W.TXT"))  # the d bit allows it
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name in ("PLAIN.TXT", "P.TXT", "O.TXT", "GROW.TXT"):
                assert tree[name].extras == (), (name, tree[name].extras)
            assert tree["PLAIN.TXT"].raw == plain
            assert tree["V.TXT"].extras == (vendor_extension(98),)
            assert comment_of(tree["Ж name.txt"]) == b"under -n"
            assert "DIR/C renamed.TXT" not in tree and "W.TXT" not in tree
            assert v.read_file(tree["D.TXT"]) == b"D.TXT"  # one byte rewritten in place
            assert v.free_clusters() == free + 2, (v.free_clusters(), free)


def examine64(b, kind, arg1, fib=None):
    """Send ACTION_EXAMINE_OBJECT64/NEXT64/FH64 (26408-26410), return (res1, res2, the 260-byte block)."""
    if fib is None:
        fib = b.vh.alloc.alloc_memory(260, label="FIB64")
        b.mem.w_block(fib.addr, b"\xa5" * 260)
    b.launcher.send_packet(b.state, kind, [arg1, fib.addr >> 2])
    reply = b._run_until_replies()[-1]
    return reply[2], reply[3], bytes(b.mem.r_block(fib.addr, 260)), fib


def case_examine64(driver):
    """The 64-bit examine packets give the full size of a file over 4 GiB, walk a directory and fail like the 32-bit ones."""
    import struct

    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "e64.img"
        with ex.mkfs(image, 9 * 1024**3, "E64", cluster_kib=64) as v:
            v.mkdir("d")
            v.add_file("d/big.bin", size=BIG, fill=MARKS)
            v.add_file("d/small.txt", b"small file")
        b = bridge(image, driver)
        run = b._run_until_replies
        b._run_until_replies = lambda *args, **kw: run(
            *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
        )

        def fields(raw):
            name = raw[8 : 8 + raw[8] + 1][1:].decode("latin-1")
            _key, kind = struct.unpack_from(">Ii", raw, 0)
            _prot, entry, size32, _blocks32 = struct.unpack_from(">iiII", raw, 116)
            high, low, bhigh, blow = struct.unpack_from(">IIII", raw, 228)
            return {
                "name": name,
                "type": kind,
                "entry": entry,
                "size": high << 32 | low,
                "size32": size32,
                "blocks": bhigh << 32 | blow,
                "owner": raw[224:228],
                "tail": raw[244:260],
            }

        try:
            lock, _, locks = b.locate_path("/d/big.bin")
            res1, res2, raw, fib = examine64(b, 26408, lock)
            f = fields(raw)
            assert res1 != 0 and res2 == 0, (res1, res2)
            assert (f["name"], f["type"], f["entry"], f["size"]) == ("big.bin", -3, -3, BIG), f
            assert (
                f["blocks"] >= BIG // 512 and f["tail"] == bytes(16) and f["owner"] == bytes(4)
            ), f
            assert f["size32"] == 0, f  # fib_Size is 0 above 2 GiB
            handle, hlock = reopen(b, "/d/big.bin", os.O_RDONLY)
            res1, res2, raw, _ = examine64(b, 26410, b.mem.r32(handle + 36))
            assert res1 != 0 and fields(raw)["size"] == BIG, (res1, fields(raw))
            res1, res2, raw, _ = examine64(b, 26410, 0)
            assert (res1, res2) == (0, 211), (res1, res2)
            done(b, handle, hlock)
            for lk in reversed(locks):
                b.free_lock(lk)
            lock, _, locks = b.locate_path("/d")
            res1, res2, raw, fib = examine64(b, 26408, lock)
            assert res1 != 0 and fields(raw)["type"] == 2 and fields(raw)["size"] == 0, fields(raw)
            seen = {}
            while True:
                res1, res2, raw, _ = examine64(b, 26409, lock, fib)
                if not res1:
                    assert res2 == 232, res2
                    break
                f = fields(raw)
                seen[f["name"]] = f["size"]
                assert f["size32"] == (0 if f["size"] > 0x7FFFFFFF else f["size"]), f
                assert len(seen) < 5
            assert seen == {"big.bin": BIG, "small.txt": 10}, seen
            st = b.stat_path("/d/big.bin")
            assert st["size"] == 0xFFFFFFFF, st  # the 32-bit examine still clamps
            for lk in reversed(locks):
                b.free_lock(lk)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report


def protect(b, name, bits):
    """ACTION_SET_PROTECT on a name in the root."""
    _, bname = b._alloc_bstr(name)
    b.launcher.send_packet(b.state, 21, [0, 0, bname, bits])
    reply = b._run_until_replies()[-1]
    assert reply[2] != 0, reply


def raw_file(v, entry, size):
    """The first size bytes on disk, ValidDataLength ignored."""
    from dataclasses import replace

    return v.read_file(replace(entry, valid=entry.size), 0, size)


def case_valid_zero(driver):
    """A file with ValidDataLength 0 below its DataLength shows the DataLength and reads as zeros."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vz.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VZERO") as v:
            cs = v.cluster_size
            size = cs * 3 + 100
            v.add_file("ZERO.BIN", payload(size, 81), valid=0)
        b = bridge(image, driver)
        try:
            assert b.stat_path("/ZERO.BIN")["size"] == size, b.stat_path("/ZERO.BIN")
            assert b.read_file("/ZERO.BIN", size, 0) == bytes(size)
            assert b.read_file("/ZERO.BIN", 300, cs - 100) == bytes(300)
        finally:
            b.shutdown_handler()
            b.close()


def case_valid_middle(driver):
    """ValidDataLength inside a cluster of a fragmented file: data before it, zeros behind it, for whole-cluster and partial reads."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vm.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VMID") as v:
            cs = v.cluster_size
            size, valid = cs * 4 + 300, cs + 700
            data = payload(size, 82)
            v.add_file("MID.BIN", data, contiguous=False, valid=valid)
        want = data[:valid] + bytes(size - valid)
        b = bridge(image, driver)
        try:
            assert b.stat_path("/MID.BIN")["size"] == size, b.stat_path("/MID.BIN")
            assert b.read_file("/MID.BIN", size, 0) == want
            assert b.read_file("/MID.BIN", 1000, valid - 500) == want[valid - 500 : valid + 500]
            assert b.read_file("/MID.BIN", 100, valid - 100) == data[valid - 100 : valid]
            assert b.read_file("/MID.BIN", cs * 2, cs * 2) == bytes(cs * 2)
        finally:
            b.shutdown_handler()
            b.close()


def case_valid_metadata(driver):
    """Rename, Protect and SetDate on files with ValidDataLength below DataLength keep both lengths and every cluster."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vmeta.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VMETA") as v:
            cs = v.cluster_size
            size, valid = cs * 3 + 100, cs + 50
            v.add_file("META.BIN", payload(size, 83), valid=valid)
            v.add_file("FRAG.BIN", payload(size, 84), contiguous=False, valid=valid)
            free = v.free_clusters()
        b = bridge(image, driver)
        try:
            okay(b.rename_object(0, "META.BIN", 0, "renamed meta file.bin"))
            protect(b, "FRAG.BIN", 5)
            stamp = b.vh.alloc.alloc_memory(12, label="stamp")
            for offset, value in ((0, 17000), (4, 600), (8, 0)):
                b.mem.w32(stamp.addr + offset, value)
            _, name = b._alloc_bstr("FRAG.BIN")
            b.launcher.send_packet(b.state, 34, [0, 0, name, stamp.addr])  # ACTION_SET_DATE
            assert b._run_until_replies()[-1][2] != 0
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name in ("renamed meta file.bin", "FRAG.BIN"):
                assert (tree[name].size, tree[name].valid) == (size, valid), (name, tree[name])
            assert tree["FRAG.BIN"].attrs & 1, tree["FRAG.BIN"].attrs
            assert v.free_clusters() == free, (v.free_clusters(), free)


def case_valid_delete(driver):
    """Deleting contiguous and fragmented files with ValidDataLength below DataLength frees all their clusters."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vdel.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VDEL") as v:
            cs = v.cluster_size
            free = v.free_clusters()
            size = cs * 4 + 10
            v.add_file("CONT0.BIN", payload(size, 85), valid=0)
            v.add_file("CONTM.BIN", payload(size, 86), valid=cs + 10)
            v.add_file("FRAG.BIN", payload(size, 87), contiguous=False, valid=cs + 10)
            v.add_file("KEEP.BIN", payload(cs, 88))
            kept = v.free_clusters()
        b = bridge(image, driver)
        try:
            for name in ("CONT0.BIN", "CONTM.BIN", "FRAG.BIN"):
                okay(b.delete_object(0, name))
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, {"KEEP.BIN": payload(cs, 88)})
        with ex.ExFat(image) as v:
            assert v.free_clusters() == free - 1, (v.free_clusters(), free, kept)


def case_valid_write_gap(driver):
    """Writes behind ValidDataLength zero the gap on disk and move ValidDataLength; a remount reads the same and fsck.exfat accepts it."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vgap.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VGAP") as v:
            cs = v.cluster_size
            size, valid = cs * 3 + 100, cs + 50
            v.add_file("APP.BIN", payload(size, 89), valid=valid)
            v.add_file("MID.BIN", payload(size, 90), contiguous=False, valid=valid)
            v.add_file("LONG.BIN", payload(cs * 40, 97), valid=100)  # a gap of several fill buffers
        extra, patch, inner = payload(5000, 91), payload(200, 92), payload(20, 93)
        where = cs * 2 + 10
        want = {
            "APP.BIN": payload(size, 89)[:valid] + bytes(size - valid) + extra,
            "MID.BIN": bytearray(payload(size, 90)[:valid] + bytes(size - valid)),
            "LONG.BIN": payload(cs * 40, 97)[:100] + bytes(cs * 40 - 100) + extra,
        }
        want["MID.BIN"][where : where + 200] = patch
        want["MID.BIN"][10:30] = inner
        want["MID.BIN"] = bytes(want["MID.BIN"])
        valids = {"APP.BIN": size + 5000, "MID.BIN": where + 200, "LONG.BIN": cs * 40 + 5000}
        b = bridge(image, driver)
        try:
            for name in ("APP.BIN", "LONG.BIN"):
                handle, lock = reopen(b, "/" + name)
                seek(b, handle, 0, 1)  # OFFSET_END
                assert b.write_raw(handle, extra) == 5000, name
                done(b, handle, lock)
            handle, lock = reopen(b, "/MID.BIN")
            assert b.write_handle_at(handle, where, patch) == (200, 0)
            assert b.write_handle_at(handle, 10, inner) == (20, 0)
            done(b, handle, lock)
            for name, data in want.items():
                assert b.read_file("/" + name, len(data) + 10, 0) == data, name
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name, data in want.items():
                assert (tree[name].size, tree[name].valid) == (len(data), valids[name]), (
                    name,
                    tree[name],
                )
                assert raw_file(v, tree[name], valids[name]) == data[: valids[name]], name
                assert v.read_file(tree[name]) == data, name
        b = bridge(image, driver)
        try:
            for name, data in want.items():
                assert b.read_file("/" + name, len(data) + 10, 0) == data, name
        finally:
            b.shutdown_handler()
            b.close()


def case_valid_set_size(driver):
    """SetFileSize cuts ValidDataLength with the size and keeps it when the file grows; the grown part reads as zeros."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vsize.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VSIZE") as v:
            cs = v.cluster_size
            size, valid = cs * 3 + 100, cs + 50
            data = payload(size, 94)
            v.add_file("SIZE.BIN", data, valid=valid)
        b = bridge(image, driver)
        try:
            handle, lock = reopen(b, "/SIZE.BIN")
            assert b.set_handle_size(handle, cs * 2) == cs * 2
            assert b.read_handle_at(handle, 0, cs * 2) == data[:valid] + bytes(cs * 2 - valid)
            assert b.set_handle_size(handle, cs) == cs
            assert b.set_handle_size(handle, cs * 2 + 10) == cs * 2 + 10
            assert b.read_handle_at(handle, 0, cs * 3) == data[:cs] + bytes(cs + 10)
            done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            entry = v.walk()["SIZE.BIN"]
            assert (entry.size, entry.valid) == (cs * 2 + 10, cs), entry
            assert v.read_file(entry) == data[:cs] + bytes(cs + 10)


def case_valid_clamp(driver):
    """ValidDataLength above DataLength is clamped: the file shows and reads its DataLength only, and Protect writes the clamped value."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "vclamp.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "VCLAMP") as v:
            cs = v.cluster_size
            data, other = payload(1000, 95), payload(cs * 3, 96)
            v.add_file("BAD.BIN", data, valid=cs * 3)
            v.add_file("OTHER.BIN", other)
            tree = v.walk()
            assert tree["OTHER.BIN"].first == tree["BAD.BIN"].first + 1, tree
        b = bridge(image, driver)
        try:
            assert b.stat_path("/BAD.BIN")["size"] == 1000, b.stat_path("/BAD.BIN")
            assert b.read_file("/BAD.BIN", cs * 3, 0) == data
            protect(b, "BAD.BIN", 0)
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, {"BAD.BIN": data, "OTHER.BIN": other})
        with ex.ExFat(image) as v:
            entry = v.walk()["BAD.BIN"]
            assert (entry.size, entry.valid) == (1000, 1000), entry


def case_upcase_table(driver):
    """Names compare through the volume's up-case table: units it keeps apart open their own files in either directory order, units it folds (also from U+0200 on) open, overwrite and never duplicate one entry."""
    start = {
        "\u0131.txt": b"dotless i",
        "I.txt": b"capital I",
        "Iz.txt": b"capital I first",
        "\u0131z.txt": b"dotless i last",
        "\u00b5.txt": b"micro",
        "\u039c.txt": b"capital mu",
        "\u017f.txt": b"long s",
        "S.txt": b"capital S",
        "\u01cd.txt": b"A caron",
        "\u0181.txt": b"B hook",
        "\u1f08.txt": b"alpha psili",
        "\u0416.txt": b"zhe",
        "\u03a3.txt": b"sigma",
    }
    want = dict(start)
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "upcase.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "UPCASE") as v:
            for name, data in start.items():
                v.add_file(name, data)
        b = bridge(image, driver, "n%")
        try:
            for name, data in start.items():
                assert b.read_file("/" + escaped(name), 100, 0) == data, name
            for name, other in (
                ("\u01cd.txt", "\u01ce.txt"),
                ("\u0181.txt", "\u0253.txt"),
                ("\u1f08.txt", "\u1f00.txt"),
                ("\u0416.txt", "\u0436.TXT"),
                ("\u03a3.txt", "\u03c3.txt"),
                ("\u03a3.txt", "\u03c2.txt"),
            ):
                assert b.read_file("/" + escaped(other), 100, 0) == want[name], other
            b.put("/I.txt", b"new capital I")
            want["I.txt"] = b"new capital I"
            b.put("/" + escaped("\u01ce.txt"), b"a caron")
            want["\u01cd.txt"] = b"a caron"
            b.put("/" + escaped("\u0253.TXT"), b"b hook")
            want["\u0181.txt"] = b"b hook"
            b.flush_volume()
            assert sorted(e["name"] for e in b.list_dir_path("/")) == sorted(
                escaped(n) for n in want
            )
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)


def upcase_entry(v):
    """Image offset of the up-case table directory entry."""
    for cluster in v.chain(v.root):
        data = v.read_cluster(cluster)
        for at in range(0, len(data), 32):
            if data[at] == 0x82:
                return v.cluster_offset(cluster) + at
    raise AssertionError("no up-case table entry")


def table_checksum(data):
    """TableChecksum of the up-case table bytes."""
    total = 0
    for byte in data:
        total = ((total >> 1) | (total & 1) << 31) + byte & 0xFFFFFFFF
    return total


def table_words(v):
    """The up-case table on the disk as words."""
    data = v.read(v.cluster_offset(v.upcase_first), v.upcase_len)
    return list(struct.unpack("<%dH" % (len(data) // 2), data))


def encode(words):
    """Little-endian bytes of table words."""
    return b"".join(struct.pack("<H", w) for w in words)


def set_upcase(v, words, length=None, checksum=None, odd=False):
    """Write words as the up-case table and its entry; length (default the data) and checksum (default right) may be wrong on purpose."""
    data = encode(words) + (b"\0" if odd else b"")
    assert len(data) <= -(-v.upcase_len // v.cluster_size) * v.cluster_size, (
        "table outgrows its clusters"
    )
    v.write(v.cluster_offset(v.upcase_first), data)
    length = len(data) if length is None else length
    entry = upcase_entry(v)
    v.write(
        entry + 4,
        struct.pack("<I", table_checksum(data[:length]) if checksum is None else checksum),
    )
    v.write(entry + 24, struct.pack("<Q", length))


def run_end(words):
    """The table with its identity tail written as one FFFF run."""
    tail = 0
    while words[-1 - tail] == 0x10000 - 1 - tail:
        tail += 1
    return words[: len(words) - tail] + [0xFFFF, tail]


def disk_state(b):
    """id_DiskState from ACTION_DISK_INFO."""
    info = b.vh.alloc.alloc_memory(36, label="InfoData")
    try:
        b.mem.w_block(info.addr, bytes(36))
        b.launcher.send_disk_info(b.state, info.addr)
        assert b._run_until_replies()[-1][2], "ACTION_DISK_INFO failed"
        return b.mem.r32(info.addr + 8)
    finally:
        b.vh.alloc.free_memory(info)


def case_upcase_checked(driver):
    """Only a valid up-case table is used: an empty, odd, cut, overshooting or wrongly summed table, or other ASCII mappings, mount read only and a name in the other case opens the file without a second entry; tables ending in an FFFF run or in the literal FFFF of the last unit work read-write."""

    def run(image, writable):
        b = bridge(image, driver)
        try:
            assert b.read_file("/a.txt", 100, 0) == b"original"
            for _ in range(50):
                state = disk_state(b)
                if state != 81:  # ID_VALIDATING: the bitmap scan runs
                    break
            assert state == (82 if writable else 80), state  # ID_VALIDATED, ID_WRITE_PROT
            opened = b.open_file("/a.txt", os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
            if opened:
                assert b.write_raw(opened[0], b"rewritten") == 9
                done(b, *opened)
            assert bool(opened) == writable, opened
            b.flush_volume()
            assert listing(b, "/") == {"A.TXT": (False, 9 if writable else 8)}, listing(b, "/")
        finally:
            b.shutdown_handler()
            b.close()

    def last_run(w):
        return max(i for i in range(len(w) - 1) if w[i] == 0xFFFF)

    bad = {
        "empty": lambda w: dict(words=w, length=0),
        "odd": lambda w: dict(words=w, odd=True),
        "ends in a run marker": lambda w: dict(words=w[: last_run(w) + 1]),
        "ends before the last unit": lambda w: dict(words=w[:-1]),
        "entry past the last unit": lambda w: dict(words=w + [0x41]),
        "run past the last unit": lambda w: dict(words=run_end(w)[:-1] + [run_end(w)[-1] + 1]),
        "wrong checksum": lambda w: dict(words=w, checksum=table_checksum(encode(w)) ^ 1),
        "other ASCII mapping": lambda w: dict(words=w[:0x71] + [0x71] + w[0x72:]),
    }
    good = {
        "literal FFFF at the end": lambda w: dict(words=w),
        "FFFF run at the end": lambda w: dict(words=run_end(w)),
    }
    with tempfile.TemporaryDirectory() as d:
        for name, how in list(bad.items()) + list(good.items()):
            image = Path(d) / "checked.img"
            with ex.mkfs(image, 64 * 1024 * 1024, "CHECKED") as v:
                v.add_file("A.TXT", b"original")
                words = table_words(v)
                assert words[-1] == 0xFFFF and words[0x71] == 0x51, "mkfs.exfat table changed"
                set_upcase(v, **how(words))
            try:
                run(image, name in good)
            except AssertionError as e:
                raise AssertionError(f"{name}: {e}") from None
            if name in good:
                ok, report = ex.fsck(image)
                assert ok, (name, report)


def case_upcase_missing(driver):
    """Without an up-case table the volume mounts read only and names still match by the built-in rules."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "noup.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "NOUP") as v:
            v.add_file("\u0416 file.txt", b"zhe")
            for cluster in v.chain(v.root):
                data = v.read_cluster(cluster)
                for at in range(0, len(data), 32):
                    if data[at] == 0x82:
                        v.write(v.cluster_offset(cluster) + at, b"\x02")
        b = bridge(image, driver)
        try:
            assert b.read_file("/" + escaped("\u0436 FILE.txt", "^"), 100, 0) == b"zhe"
            for _ in range(50):
                state = disk_state(b)
                if state != 81:  # ID_VALIDATING: the bitmap scan runs
                    break
            assert state == 80, state  # ID_WRITE_PROT
            opened = b.open_file("/new.txt", os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
            if opened:
                done(b, *opened)
            assert opened is None
        finally:
            b.shutdown_handler()
            b.close()


def case_big_clusters(driver):
    """Writes, unaligned rewrites and a growing directory with clusters of more than 128 blocks."""
    for kib in (128, 512, 2048):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "big.img"
            size = kib * 1024 + 300001
            patched = bytearray(payload(size, 201))
            with ex.mkfs(image, 1024 * 1024 * 1024, "BIG", cluster_kib=kib) as v:
                v.add_file("PATCH.BIN", bytes(patched), contiguous=False)
            want = {"NEW.BIN": payload(size, 202), "sub": None}
            b = bridge(image, driver)
            try:
                handle, lock = b.open_file("/NEW.BIN", os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
                for start in range(0, size, 7001):  # small parts go through the block buffer
                    part = want["NEW.BIN"][start : start + 7001]
                    assert b.write_raw(handle, part) == len(part), (kib, start)
                done(b, handle, lock)
                handle, lock = reopen(b, "/PATCH.BIN")
                for i, where in enumerate((5, 65530, 65536 + 511, kib * 1024 - 3, size - 700)):
                    part = payload(600, 210 + i)
                    assert b.write_handle_at(handle, where, part) == (600, 0), (kib, where)
                    patched[where : where + 600] = part
                done(b, handle, lock)
                want["PATCH.BIN"] = bytes(patched)
                b.free_lock(okay(b.create_dir(0, "sub")))
                for i in range(40):
                    name = f"sub/{i:02}-{'n' * 90}.txt"
                    b.put("/" + name, f"{kib} {i}".encode())
                    want[name] = f"{kib} {i}".encode()
            finally:
                b.shutdown_handler()
                b.close()
            check_tree(image, want)


@contextlib.contextmanager
def machine_ram(mib):
    """The emulated machine gets mib MiB of memory instead of 8."""
    machine, memory = amifuse.vamos_runner.Machine, amifuse.vamos_runner.MemoryMap
    original, access = machine.from_cfg, memory.setup_hw_access

    def from_cfg(config, *args, **kwargs):
        config.ram_size = mib * 1024
        return original(config, *args, **kwargs)

    machine.from_cfg = from_cfg
    memory.setup_hw_access = lambda self, mode: access(self, "disable")  # its place is memory
    try:
        yield
    finally:
        machine.from_cfg, memory.setup_hw_access = original, access


def case_largest_clusters(driver):
    """A volume with clusters of 32 MiB, 65536 blocks, mounts, its files are read and a new one is written."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "c32.img"
        with ex.mkfs(image, 2 * 1024**3, "C32M", cluster_kib=32768) as v:
            v.add_file("A.BIN", payload(5000, 3))
        with machine_ram(256):  # a block buffer holds a cluster
            b = bridge(image, driver)
        try:
            assert b.volume_name() == "C32M", b.volume_name()
            assert listing(b, "/") == {"A.BIN": (False, 5000)}
            assert b.read_file("/A.BIN", 5000, 0) == payload(5000, 3)
            b.put("/B.BIN", payload(300001, 4))
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, {"A.BIN": payload(5000, 3), "B.BIN": payload(300001, 4)})


def case_dir_without_cluster(driver):
    """A directory without a cluster is empty: it hides the root's files, takes new ones and can be deleted."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "nodir.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "NODIR") as v:
            v.add_file("ROOT.TXT", b"root")
            for name in ("fill", "gone"):
                v.add_entry(None, name, 0x10, 0, 0, 0, 0)
        want = {"ROOT.TXT": b"root", "fill": None}
        b = bridge(image, driver)
        try:
            for name in ("fill", "gone"):
                assert listing(b, "/" + name) == {}, name
                assert exall(b, name) == {}, name
                assert b.locate(0, name + "/ROOT.TXT")[0] == 0, name
            okay(b.delete_object(0, "gone"))
            for i in range(3):
                b.put(f"/fill/f{i}.txt", f"f{i}".encode())
                want[f"fill/f{i}.txt"] = f"f{i}".encode()
            assert set(listing(b, "/fill")) == {"f0.txt", "f1.txt", "f2.txt"}
            assert set(listing(b, "/")) == {"ROOT.TXT", "fill"}
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)


def case_size_beyond_volume(driver):
    """Packet 8003 refuses a size the volume cannot hold with 221 (disk is full) and leaves the file alone."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "huge.img"
        data = payload(10000, 221)
        with ex.mkfs(image, 64 * 1024 * 1024, "HUGE") as v:
            v.add_file("F.BIN", data)
            shift = v.cluster_size.bit_length() - 1
        b = bridge(image, driver)
        try:
            handle, lock = reopen(b, "/F.BIN")
            for size in (2**27, 2**32, 2 ** (32 + shift), 2 ** (32 + shift) + 5, 2**62, 2**63 - 1):
                r = packet64(b, 8003, handle, size >> 32, size & 0xFFFFFFFF, 0xFFFFFFFF)
                assert (r["res1"], r["res2"]) == (FALSE64, 221), (size, r)
                assert packet64(b, 8004, handle)["res1"] == len(data), size
            done(b, handle, lock)
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, {"F.BIN": data})


def case_active_fat(driver):
    """With two FATs the allocation bitmap of the active one counts and is written; without that bitmap the volume is write protected."""
    for active, both in ((0, True), (1, True), (1, False)):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "two.img"
            with ex.mkfs(image, 64 * 1024 * 1024, "TWOFAT") as v:
                v.add_file("KEEP.BIN", payload(20000, 231))
                second = v.allocate(-(-v.bitmap_len // v.cluster_size))
                for a, c in zip(second, second[1:] + [ex.EOC], strict=True):
                    v.fat_set(a, c)
                other = v.allocate(8)  # used in the second bitmap only
                size = v.fat_length * v.sector
                fat2 = v.fat_offset * v.sector + size
                assert fat2 + size <= v.heap_offset * v.sector
                v.write(fat2, v.read(v.fat_offset * v.sector, size))
                bitmap = v.read(v.cluster_offset(v.bitmap_first), v.bitmap_len)
                v.write(v.cluster_offset(second[0]), bitmap)
                for cluster in other:
                    v.bit_set(cluster, False)
                root = bytearray(v.read_cluster(v.root))
                slot = next(i for i in range(0, len(root), 32) if root[i] == 0)
                entry = struct.pack("<BB18xIQ", 0x81, 1, second[0], v.bitmap_len)
                if both:
                    root[slot : slot + 32] = entry
                v.write_cluster(v.root, bytes(root))
                boot_change(v, {110: 2, 106: active})
                bitmaps = [v.cluster_offset(v.bitmap_first), v.cluster_offset(second[0])]
                length, cs = v.bitmap_len, v.cluster_size
                before = [v.read(at, length) for at in bitmaps]
            b = bridge(image, driver)
            try:
                assert b.read_file("/KEEP.BIN", 20000, 0) == payload(20000, 231)
                if both:
                    b.put("/NEW.BIN", payload(cs * 3, 232))
                    assert b.read_file("/NEW.BIN", cs * 3, 0) == payload(cs * 3, 232)
                else:
                    lock, err = b.create_dir(0, "no")
                    assert (lock, err) == (0, 214), (lock, err)  # disk is write protected
            finally:
                b.shutdown_handler()
                b.close()
            with ex.ExFat(image) as v:
                after = [v.read(at, length) for at in bitmaps]
                assert after[1 - active] == before[1 - active], (active, both)
                used = [
                    sum(x.bit_count() for x in part) for part in (before[active], after[active])
                ]
                assert used[1] - used[0] == (3 if both else 0), (active, both, used)
                if both and active:
                    v.fat_offset += v.fat_length
                assert v.read_file(v.walk()["KEEP.BIN"]) == payload(20000, 231)
                if both:
                    new = v.walk()["NEW.BIN"]
                    chain = v.chain(new.first, new.size, new.contiguous)
                    assert not (active and set(chain) & set(other)), chain
                    assert v.read_file(new) == payload(cs * 3, 232)


def case_full_directory(driver):
    """A directory that ends with deleted entries and has no unused one: a missing name is not found and new files enlarge it."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "fulldir.img"
        want = {"full": None}
        with ex.mkfs(image, 64 * 1024 * 1024, "FULLDIR", cluster_kib=4) as v:
            v.mkdir("full")
            for i in range(32):  # 4 entries each, 128 in the cluster
                v.add_file(f"full/name-of-20-chars-{i:03}", f"{i}".encode())
                want[f"full/name-of-20-chars-{i:03}"] = f"{i}".encode()
            assert v.walk()["full"].size == v.cluster_size
        b = bridge(image, driver)
        try:
            okay(b.delete_object(0, "full/name-of-20-chars-031"))
            del want["full/name-of-20-chars-031"]
            assert b.locate(0, "full/missing") == (0, 205), b.locate(0, "full/missing")
            for i in range(3):
                b.put(f"/full/more{i}.txt", f"more{i}".encode())
                want[f"full/more{i}.txt"] = f"more{i}".encode()
            assert len(listing(b, "/full")) == 34
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, want)


def case_dot_names(driver):
    """The names . and .. are refused with 210 (invalid component name), names that start with a dot are not."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "dots.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "DOTS") as v:
            v.add_file("A.TXT", b"a")
        b = bridge(image, driver)
        try:
            for name in (".", ".."):
                assert b.create_dir(0, name) == (0, 210), name
                assert dos(b, 17, 0, bstr(b, "A.TXT"), 0, bstr(b, name)) == (0, 210), name
            for name in ("...", ".x", "..x"):
                b.free_lock(okay(b.create_dir(0, name)))
        finally:
            b.shutdown_handler()
            b.close()
        check_tree(image, {"A.TXT": b"a", "...": None, ".x": None, "..x": None})


def boot_change(v, changes):
    """Write bytes (offset -> value) into both boot sectors and fix the checksums."""
    for base in (0, 12 * v.sector):
        for offset, value in changes.items():
            v.write(base + offset, bytes([value]))
        total = ex.boot_checksum(v.read(base, 11 * v.sector))
        v.write(base + 11 * v.sector, struct.pack("<I", total) * (v.sector // 4))


def case_revision(driver):
    """Minor revisions mount, another major revision is no DOS disk."""
    for minor, major, want in (
        (0, 1, b"DOS\0"),
        (7, 1, b"DOS\0"),
        (0, 2, b"NDOS"),
        (0, 0, b"NDOS"),
    ):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "rev.img"
            with ex.mkfs(image, 64 * 1024 * 1024, "REV") as v:
                boot_change(v, {104: minor, 105: major})
            b = bridge(image, driver)
            try:
                assert disk_type(b) == want, (major, minor, disk_type(b))
            finally:
                b.shutdown_handler()
                b.close()


def case_owner64(driver):
    """The 64-bit examine packets return the owner, and 0 for a file without one."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "own64.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "OWN64") as v:
            v.add_file("O.TXT", b"owned")
            v.add_file("N.TXT", b"not owned")
        b = bridge(image, driver)
        try:
            okay(dos(b, 1036, 0, 0, bstr(b, "O.TXT"), 1234 << 16 | 567))  # ACTION_SET_OWNER
            for name, owner in (("/O.TXT", (1234, 567)), ("/N.TXT", (0, 0))):
                handle, hlock = reopen(b, name, os.O_RDONLY)
                lock, _, locks = b.locate_path(name)
                for kind, arg in ((26408, lock), (26410, b.mem.r32(handle + 36))):
                    res1, _, raw, _ = examine64(b, kind, arg)
                    assert res1, (name, kind)
                    assert struct.unpack_from(">HH", raw, 224) == owner, (name, kind)
                for lk in reversed(locks):
                    b.free_lock(lk)
                done(b, handle, hlock)
        finally:
            b.shutdown_handler()
            b.close()


def case_clear_to_zero(driver):
    """The first write clears ClearToZero in the volume flags, a mount without a write keeps it."""
    for write in (False, True):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "ctz.img"
            with ex.mkfs(image, 64 * 1024 * 1024, "CTZ") as v:
                v.add_file("A.TXT", b"a")
                v.write(106, b"\x08")
            b = bridge(image, driver)
            try:
                assert b.read_file("/A.TXT", 1, 0) == b"a"
                if write:
                    b.put("/B.TXT", b"b")
            finally:
                b.shutdown_handler()
                b.close()
            assert image.open("rb").read(512)[106] == (0 if write else 8), write


def root_entry(v, entry):
    """Write a raw entry into the first unused slot of the root directory."""
    root = bytearray(v.read_cluster(v.root))
    slot = next(i for i in range(0, len(root), 32) if root[i] == 0)
    root[slot : slot + 32] = entry
    v.write_cluster(v.root, bytes(root))


def case_unknown_root_entries(driver):
    """An unknown critical entry in the root makes the volume read only, an unknown benign one does not."""
    for kind, writable in ((0x84, False), (0x9F, False), (0xA5, True), (0x04, True)):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "crit.img"
            with ex.mkfs(image, 64 * 1024 * 1024, "CRIT") as v:
                v.add_file("A.TXT", b"a")
                root_entry(v, bytes([kind]) + bytes(31))
            b = bridge(image, driver)
            try:
                assert b.read_file("/A.TXT", 1, 0) == b"a", hex(kind)
                lock, err = b.create_dir(0, "new")
                assert (bool(lock), err) == (writable, 0 if writable else 214), (hex(kind), err)
                if lock:
                    b.free_lock(lock)
            finally:
                b.shutdown_handler()
                b.close()


def case_fragmented_bitmap(driver):
    """An allocation bitmap in two pieces makes the volume read only; without links in the FAT it counts as one piece."""
    for linked in (True, False):
        with tempfile.TemporaryDirectory() as d:
            image = Path(d) / "frag.img"
            with ex.mkfs(image, 256 * 1024 * 1024, "FRAG", cluster_kib=4) as v:
                v.add_file("A.TXT", b"a")
                second = v.bitmap_first + 1
                assert v.bitmap_len > v.cluster_size and v.fat_get(v.bitmap_first) == second
                if linked:
                    v.allocate(3)
                    other = v.allocate(1)[0]
                    v.write_cluster(other, v.read_cluster(second))
                    v.fat_set(v.bitmap_first, other)
                    v.fat_set(other, ex.EOC)
                else:
                    v.fat_set(v.bitmap_first, 0)
                bitmap = v.read(v.cluster_offset(v.bitmap_first), v.bitmap_len)
            b = bridge(image, driver)
            try:
                assert b.read_file("/A.TXT", 1, 0) == b"a", linked
                lock, err = b.create_dir(0, "new")
                assert (bool(lock), err) == (not linked, 214 if linked else 0), (linked, err)
                if lock:
                    b.free_lock(lock)
            finally:
                b.shutdown_handler()
                b.close()
            if linked:
                with ex.ExFat(image) as v:
                    assert v.read(v.cluster_offset(v.bitmap_first), v.bitmap_len) == bitmap


def labels(v):
    """The volume label entries in use."""
    return [e[2 : 2 + e[1] * 2].decode("utf-16-le") for e in v._raw_root_entries() if e[0] == 0x83]


def case_labels(driver):
    """Relabel and Format write the name as typed, with one label entry on the volume, and the name reads back."""
    typed = ("M\xfcll-\xe9 ab", "\xe5ngstr\xf6m", "a/b?c", "ELEVENCHARS and more")
    want = ("M\xfcll-\xe9 ab", "\xe5ngstr\xf6m", "a_b_c", "ELEVENCHARS")
    for name, label in zip(typed, want, strict=True):
        for how in ("blank", "named", "format"):
            with tempfile.TemporaryDirectory() as d:
                image = Path(d) / "label.img"
                with ex.mkfs(image, 64 * 1024 * 1024, "OLD") as v:
                    if how == "blank":  # an entry in use with no characters
                        root = bytearray(v.read_cluster(v.root))
                        slot = next(i for i in range(0, len(root), 32) if root[i] == 0x83)
                        root[slot + 1 : slot + 32] = bytes(31)
                        v.write_cluster(v.root, bytes(root))
                b = format_exfat(image, driver, name) if how == "format" else bridge(image, driver)
                try:
                    if how != "format":
                        okay(dos(b, 9, bstr(b, name)))  # ACTION_RENAME_DISK
                finally:
                    b.shutdown_handler()
                    b.close()
                with ex.ExFat(image) as v:
                    assert labels(v) == [label], (how, labels(v))
                ok, report = ex.fsck(image)
                assert ok, report
                b = bridge(image, driver)
                try:
                    shown = b.volume_name().encode("latin-1", "replace")
                    assert shown == label.encode("latin-1"), (how, shown)
                finally:
                    b.shutdown_handler()
                    b.close()


def case_access_time(driver):
    """Protect keeps the time of the last access; a file changed later that day shows the change time."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "atime.img"
        read = {"LATER.TXT": ex.dos_stamp(day=26, hour=17), "SAME.TXT": ex.dos_stamp(hour=20)}
        with ex.mkfs(image, 64 * 1024 * 1024, "ATIME") as v:
            for name in read:
                v.add_file(name, b"x")
            root = bytearray(v.read_cluster(v.root))
            for i in range(0, len(root), 32):
                if root[i] == 0x85:
                    count = 1 + root[i + 1]
                    name = root[i + 66 : i + 96].decode("utf-16-le").rstrip("\0")
                    struct.pack_into("<I", root, i + 16, read[name])
                    parts = [bytes(root[i + 32 * n : i + 32 * n + 32]) for n in range(count)]
                    struct.pack_into("<H", root, i + 2, ex.entry_checksum(parts))
            v.write_cluster(v.root, bytes(root))
        b = bridge(image, driver)
        try:
            for name in read:
                okay(dos(b, 21, 0, 0, bstr(b, name), 5))  # ACTION_SET_PROTECT
        finally:
            b.shutdown_handler()
            b.close()
        with ex.ExFat(image) as v:
            for name, entry in v.walk().items():
                assert entry.attrs & 1, name
                assert struct.unpack_from("<I", entry.raw[0], 16)[0] == read[name], name


def case_same_hash(driver):
    """Names of one length and one NameHash are told apart, in either case, and a missing one with that hash is not found."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "hash.img"
        with ex.mkfs(image, 64 * 1024 * 1024, "HASH") as v:
            groups = {}
            for i in range(40000):
                name = f"n\xe4me{i:05}\xf8.txt"
                groups.setdefault(ex.name_hash(v.upper(name)), []).append(name)
            same = max(groups.values(), key=len)[:6]
            assert len(same) > 2, same
            for i in range(100):  # sets across block boundaries
                v.add_file(f"other{i:05}.txt" if i % 2 else f"o{i}", b"o")
            for name in same[1:]:
                v.add_file(name, name.encode())
        b = bridge(image, driver)
        try:
            for name in same[1:]:
                for typed in (name, name.upper(), name.lower()):
                    lock, err = b.locate(0, typed)
                    assert lock, (typed, err)
                    b.free_lock(lock)
                    assert b.read_file("/" + typed, 50, 0) == name.encode(), typed
            assert b.locate(0, same[0]) == (0, 205)
            b.put("/" + same[0], b"new")
            okay(b.delete_object(0, same[1]))
        finally:
            b.shutdown_handler()
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            assert v.read_file(tree[same[0]]) == b"new" and same[1] not in tree
            assert all(v.read_file(tree[n]) == n.encode() for n in same[2:])


CASES = [
    case_mount_and_read,
    case_exfat_off,
    case_escape_modes,
    case_free_space,
    case_large_file,
    case_seek32,
    case_cluster_sizes,
    case_far_fat,
    case_modify_existing,
    case_rewrite_contiguous,
    case_create_delete,
    case_write_across_4gib,
    case_write_ends_on_4gib,
    case_new_lock_after_big_file,
    case_bitmap_gaps,
    case_bitmap_nearly_full,
    case_packets64,
    case_stamped_offsets,
    case_relabel,
    case_unlabelled,
    case_format,
    case_format_dostypes,
    case_write_sector_sizes,
    case_disk_full,
    case_attributes,
    case_ticks,
    case_erase,
    case_contiguous_dir,
    case_rename_dir,
    case_vendor_entries,
    case_amiga_meta,
    case_unmapped_names,
    case_forbidden_names,
    case_work_names,
    case_percent_names,
    case_long_name_hidden,
    case_examine64,
    case_valid_zero,
    case_valid_middle,
    case_valid_metadata,
    case_valid_delete,
    case_valid_write_gap,
    case_valid_set_size,
    case_valid_clamp,
    case_upcase_table,
    case_upcase_checked,
    case_upcase_missing,
    case_big_clusters,
    case_largest_clusters,
    case_dir_without_cluster,
    case_size_beyond_volume,
    case_active_fat,
    case_full_directory,
    case_dot_names,
    case_revision,
    case_owner64,
    case_clear_to_zero,
    case_unknown_root_entries,
    case_fragmented_bitmap,
    case_labels,
    case_access_time,
    case_same_hash,
]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    args = ap.parse_args()
    with dirty_memory():
        for case in CASES:
            case(args.driver)
            print(f"{case.__name__}: ok")


if __name__ == "__main__":
    sys.exit(main())
