#!/usr/bin/env python3
"""Device errors, damaged volumes and sizes near 4 GBytes: after each of them no data go to the wrong place, no cluster gets lost or counted twice, and a failure is reported, on FAT12, FAT16, FAT32 and exFAT.

Status: handler-in-the-loop tier. Needs amifuse, dosfstools, exfatprogs and the built handler (make fat95-020).
Run: python3 tests/amifuse_faults.py [--driver FILE] [--only NAME]"""

import argparse
from pathlib import Path
import random
import shutil
import struct
import subprocess
import sys
import tempfile
from types import SimpleNamespace

from amifuse import bootstrap
from amifuse.scsi_device import IORequestStruct, ScsiDevice
from amifuse_bridge import RawFatBridge, dirty_memory
from amifuse_dosrules import (
    BEGINNING,
    CLOSE,
    CREATE_DIR,
    DELETE,
    END,
    EXCLUSIVE,
    NEW_FILE,
    OLD_FILE,
    READ_WRITE,
    SET_FILE_SIZE,
    Packets,
    Records,
)
from amifuse_exfat import bridge, packet64
from amifuse_images import inspect_image
import amifuse_media as media
from amifuse_seek import SET_COMMENT, by_hand, check, clear_dirty, data_start, volume, words
import exfat_image as ex

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import parse_debug95  # noqa: E402

PROFILES = ("fat12_1440", "fat16_32m", "fat32_128m", "exfat")
FLUSH = 27
READ, WRITE = 82, 87
RENAME, RENAME_DISK = 17, 9


class Faults:
    """Makes chosen device requests fail: fault(command, offset, length) -> bool."""

    def __init__(self, fault):
        self.fault, self.armed = fault, True

    def __enter__(self):
        self.old = old = ScsiDevice.BeginIO

        def begin_io(device, ctx, request):
            io = IORequestStruct(ctx.mem, request)
            write = io.command.val in (3, 25, 0xC001)
            moves = write or io.command.val in (2, 24, 0xC000)
            if moves and self.armed and self.fault(write, io.offset.val, io.length.val):
                io.flags.val |= 1
                io.error.val = 20
                io.actual.val = 0
                return 0
            return old(device, ctx, request)

        ScsiDevice.BeginIO = begin_io
        return self

    def __exit__(self, *exc):
        ScsiDevice.BeginIO = self.old


def start(image, driver, profile):
    return bridge(image, driver) if profile == "exfat" else RawFatBridge(image, driver)


def arg(b, fh):
    return b.mem.r32(fh + 36)


def write(b, fh, data, odd=0):
    """The result and the DOS error of a write from an even or odd address."""
    at = b.vh.alloc.alloc_memory(len(data) + 2, label="data").addr + odd
    b.mem.w_block(at, data)
    return Packets(b).send(WRITE, arg(b, fh), at, len(data))


def read(b, fh, length, odd=0):
    """The result and the DOS error of a read to an even or odd address, and the data."""
    at = b.vh.alloc.alloc_memory(length + 2, label="data").addr + odd
    result = Packets(b).send(READ, arg(b, fh), at, length)
    return result, bytes(b.mem.r_block(at, max(result[0], 0)))


def cluster_size(image, profile):
    return 1024 if profile == "exfat" else inspect_image(image).cluster_size


def used(b):
    return b.get_disk_info()["num_blocks_used"]


def mkfs(path, bits, mbytes, sectors, *more):
    with path.open("wb") as f:
        f.truncate(mbytes << 20)
    options = ["-F", str(bits), "-s", str(sectors), "-n", "FAULTS", *more]
    subprocess.run(["mkfs.fat", *options, str(path)], check=True, capture_output=True)


def link(image, links):
    """Set FAT entries in all copies."""
    v = inspect_image(image)
    width = 2 if v.fat_bits == 16 else 4
    with image.open("r+b") as f:
        for copy in range(v.fat_count):
            for a, b in links.items():
                f.seek((v.reserved_sectors + copy * v.sectors_per_fat) * 512 + a * width)
                f.write(b.to_bytes(width, "little"))


def odd_buffer(driver, d):
    """Transfers from and to an address the Mask forbids go through a buffer that is not taken for the root directory."""
    original = bootstrap.BootstrapAllocator.alloc_all

    def masked(self, *args, **how):
        result = original(self, *args, **how)
        self.mem.w32(result["env_addr"] + 56, 0x7FFFFFFE)  # de_Mask
        return result

    bootstrap.BootstrapAllocator.alloc_all = masked
    try:
        for bits, mbytes, sectors in ((12, 32, 32), (16, 192, 64), (12, 64, 64)):
            image = d / f"odd{bits}-{sectors}.img"
            mkfs(image, bits, mbytes, sectors, "-a", "-R", "1")
            data = random.Random(bits).randbytes(4 * sectors * 512)
            b = RawFatBridge(image, driver)
            p = Packets(b)
            try:
                p.put("SMALL", b"s" * 3000)
                with p.handles("BIG", NEW_FILE) as (fh,):
                    assert write(b, fh, data, 1) == (len(data), 0)
                    p.seek(fh, 0)
                    assert read(b, fh, len(data), 1) == ((len(data), 0), data)
                assert sorted(p.names()) == ["BIG", "SMALL"]
                p.put("NEW", b"n" * 10)
                assert p.content("SMALL") == b"s" * 3000 and p.content("BIG") == data
                b.shutdown_handler()
            finally:
                b.close()
            check(image, "fat")
    finally:
        bootstrap.BootstrapAllocator.alloc_all = original


def fat_unreadable(driver, d):
    """A block of the FAT that can not be read when the volume is mounted protects the volume."""
    image = d / "fat.img"
    by_hand(image, {"AAA": ([*range(1290, 1310)], 20), "BBB": ([*range(1400, 1420)], 20)})
    v = inspect_image(image)
    bad = [(v.reserved_sectors + copy * v.sectors_per_fat + 5) * 512 for copy in (0, 1)]
    before = image.read_bytes()
    with Faults(lambda w, at, n: not w and any(at < x + 512 and at + n > x for x in bad)) as f:
        b = RawFatBridge(image, driver)
        f.armed = False
        p = Packets(b)
        try:
            assert p.result(DELETE, 0, "AAA") == 214  # disk is write protected
            assert p.try_open("NEW", NEW_FILE) == 214
            p.send(FLUSH)
        finally:
            b.close()
    assert image.read_bytes() == before


def failed_append(driver, d, profile):
    """A write that can not read the cluster it starts in takes no clusters, and another handle appends to the right place."""
    b, image = volume(d, driver, profile)
    p = Packets(b)
    size = cluster_size(image, profile)
    model = bytearray(random.Random(1).randbytes(8 * size))
    try:
        p.put("FILE", bytes(model))
        b.shutdown_handler()
    finally:
        b.close()
    data = data_start(image, profile) + (15360 if profile == "exfat" else 0)  # not the bitmap
    with Faults(lambda w, at, n: not w and at >= data) as f:
        f.armed = False
        b = start(image, driver, profile)
        p = Packets(b)
        try:
            taken = used(b)
            with p.handles("FILE", READ_WRITE, READ_WRITE) as (one, two):
                p.seek(one, 0, END)
                p.seek(two, len(model) - 100)
                f.armed = True
                assert write(b, two, b"t" * (100 + 5 * size)) == (0, 225)
                f.armed = False
                assert used(b) == taken
                more = random.Random(2).randbytes(2 * size)
                assert write(b, one, more) == (len(more), 0)
                model += more
            assert p.content("FILE") == model
            b.shutdown_handler()
        finally:
            b.close()
    clear_dirty(image, profile)
    check(image, profile)


def failed_close(driver, d, profile):
    """Close reports it when it can not write the directory entry."""
    b, image = volume(d, driver, profile)
    p = Packets(b)
    data = data_start(image, profile) + (15360 if profile == "exfat" else 0)
    with Faults(lambda w, at, n: not w and at >= data) as f:
        f.armed = False
        try:
            for i in range(30):
                assert p.result(CREATE_DIR, 0, f"D{i}") == "ok"
            for i in range(30):
                p.put(f"D{i}/F", b"x")
            b.flush_volume()
            fh, _ = p.open("D0/NEW", NEW_FILE)
            assert write(b, fh, b"n" * 10000) == (10000, 0)
            for i in range(1, 30):
                b.list_dir_path(f"/D{i}")  # takes the buffers
            f.armed = True
            assert p.send(CLOSE, arg(b, fh)) == (0, 225)
        finally:
            b.close()


def close_error_keeps_others(driver, d, profile):
    """A directory block that can not be read when a file is closed costs no other file its data."""
    b, image = volume(d, driver, profile)
    p = Packets(b)
    data = data_start(image, profile) + (15360 if profile == "exfat" else 0)
    count = [0]

    def fault(w, at, n):
        if w or at < data or not count[0]:
            return False
        count[0] -= 1
        return True

    with Faults(fault):
        try:
            for i in range(30):
                assert p.result(CREATE_DIR, 0, f"D{i}") == "ok"
            for i in range(30):
                p.put(f"D{i}/F", b"x")
            b.flush_volume()
            fh, _ = p.open("D0/NEW", NEW_FILE)
            assert write(b, fh, b"n" * 10000) == (10000, 0)
            for i in range(1, 30):
                b.list_dir_path(f"/D{i}")  # takes the buffers
            p.put("ONE", b"1" * 5000)
            p.put("D1/TWO", b"2" * 5000)
            assert p.result(RENAME, 0, "D3/F", 0, "D4/MOVED") == "ok"
            count[0] = 1
            assert p.send(CLOSE, arg(b, fh)) == (0, 225)
            assert count[0] == 0
            p.put("LATER", b"3" * 5000)
            b.shutdown_handler()
        finally:
            b.close()
    b = start(image, driver, profile)
    p = Packets(b)
    try:
        for name, data in (("ONE", b"1"), ("D1/TWO", b"2"), ("LATER", b"3")):
            assert p.content(name) == data * 5000, name
        assert p.content("D4/MOVED") == b"x"
    finally:
        b.close()


def cut_before_failed_close(driver, d, profile):
    """Clusters cut off a file go to others only after its directory entry stopped using them."""
    for keep in (0, 1):
        for contiguous in (False, True) if profile == "exfat" else (False,):
            b, image = volume(d, driver, profile)
            p = Packets(b)
            size = cluster_size(image, profile)
            data = data_start(image, profile) + (15360 if profile == "exfat" else 0)
            count = [0]

            def fault(w, at, n, data=data, count=count):
                if w or at < data or not count[0]:
                    return False
                count[0] -= 1
                return True

            with Faults(fault):
                try:
                    for i in range(30):
                        assert p.result(CREATE_DIR, 0, f"D{i}") == "ok"
                    for i in range(30):
                        p.put(f"D{i}/F", b"x")
                    if not contiguous:
                        p.put("D0/CUT", b"c" * 20 * size)
                    b.shutdown_handler()
                    b.close()
                    if contiguous:
                        with ex.ExFat(image) as x:
                            x.add_file("D0/CUT", b"c" * 20 * size, contiguous=True)
                    b = start(image, driver, profile)
                    p = Packets(b)
                    fh, _ = p.open("D0/CUT", READ_WRITE)
                    assert p.resize(fh, keep * size) == keep * size
                    for i in range(1, 30):
                        b.list_dir_path(f"/D{i}")  # takes the buffers
                    count[0] = 1
                    p.send(CLOSE, arg(b, fh))
                    count[0] = 0
                    p.put("NEW", b"n" * 30 * size)
                    b.shutdown_handler()
                finally:
                    b.close()
            clear_dirty(image, profile)
            check(image, profile)
            b = start(image, driver, profile)
            p = Packets(b)
            try:
                assert p.content("D0/CUT") == b"c" * keep * size
                assert p.result(DELETE, 0, "D0/CUT") == "ok"
                p.put("THIRD", b"3" * 30 * size)
                assert p.content("NEW") == b"n" * 30 * size
            finally:
                b.close()
            image.unlink()


def entry_set_half_read(driver, d):
    """An exFAT entry set is not changed in one cluster when its other one can not be read."""
    names = [f"F{i}" for i in range(12)]
    for name in names[9:]:  # the set of F10 reaches into the second cluster
        for skip in range(3):
            image = d / "set.img"
            with ex.mkfs(image, 16 << 20, "SET", cluster_kib=1) as x:
                x.mkdir("DIR", clusters=2, contiguous=True)
                for n in names:
                    x.add_file(f"DIR/{n}", b"a" * 100)
                heap = x.cluster_offset(x.walk()["DIR"].first)
            count = [-1]

            def fault(w, at, n, heap=heap, count=count):
                if w or not heap <= at < heap + 2048 or count[0] < 0:
                    return False
                count[0] -= 1
                return count[0] < 0

            with Faults(fault):
                b = bridge(image, driver)
                p = Packets(b)
                try:
                    for i in range(30):
                        p.result(CREATE_DIR, 0, f"D{i}")
                    for i in range(30):
                        p.put(f"D{i}/F", b"x")
                    fh, _ = p.open(f"DIR/{name}", READ_WRITE)
                    assert write(b, fh, b"b") == (1, 0)
                    b.flush_volume()
                    for i in range(30):
                        b.list_dir_path(f"/D{i}")  # takes the buffers
                    count[0] = skip
                    p.send(CLOSE, arg(b, fh))
                    count[0] = -1
                    b.shutdown_handler()
                finally:
                    b.close()
            check(image, "exfat")


def one_unreadable_block(driver, d, profile, full):
    """Changes of a directory with one failed read, at each read in turn: done or 225, and the volume holds the old or the new state."""
    long = "a rather long file name which needs several directory entries "
    body = bytes(range(251)) * 40
    old = {f"SRC/{long}{i}": b"n%d" % i for i in range(full)} | {f"SRC/{long}X": body}
    old |= {f"DST/{long}{i}": b"m%d" % i for i in range(full)}
    dirs = (f"SRC/{long}dir", f"SRC/{long}empty")
    first = d / "first"
    first.mkdir()
    b, base = volume(first, driver, profile)
    p = Packets(b)
    for name in ("FILL", "SRC", "DST", *dirs):
        p.result(CREATE_DIR, 0, name)
    for i in range(24):
        p.result(CREATE_DIR, 0, f"FILL/D{i}")
        p.put(f"FILL/D{i}/K", b"k")
    old[f"{dirs[0]}/IN"] = b"inside"
    for name, data in old.items():
        p.put(name, data)
    old[dirs[1]] = None
    b.shutdown_handler()
    b.close()

    def state(b, p):
        """Every file with its contents, empty directories as None."""
        found = {}
        for top in ("SRC", "DST"):
            for entry in b.list_dir_path(f"/{top}"):
                name = f"{top}/{entry['name']}"
                assert name not in found, f"{name} twice"
                if entry["dir_type"] < 0:
                    found[name] = p.content(name)
                    continue
                inside = [e["name"] for e in b.list_dir_path(f"/{name}")]
                found |= {f"{name}/{n}": p.content(f"{name}/{n}") for n in inside}
                if not inside:
                    found[name] = None
        return found

    def renamed(a, b):
        return {b + n[len(a) :] if n.startswith(a) else n: v for n, v in old.items()}

    x, y = f"SRC/{long}X", f"DST/{long}Y"
    without = {
        op: {n: v for n, v in old.items() if n != gone} for op, gone in (("f", x), ("d", dirs[1]))
    }
    ops = {
        "create": ((NEW_FILE, f"SRC/{long}new"), old | {f"SRC/{long}new": b"new"}),
        "overwrite": ((NEW_FILE, x), old | {x: b"new"}),
        "mkdir": ((CREATE_DIR, 0, f"SRC/{long}new"), old | {f"SRC/{long}new": None}),
        "rename": ((RENAME, 0, x, 0, f"SRC/{long}Y"), renamed(x, f"SRC/{long}Y")),
        "move": ((RENAME, 0, x, 0, y), renamed(x, y)),
        "move dir": ((RENAME, 0, dirs[0], 0, y), renamed(dirs[0], y)),
        "delete": ((DELETE, 0, x), without["f"]),
        "delete dir": ((DELETE, 0, dirs[1]), without["d"]),
        "label": ((RENAME_DISK, "OTHER"), old),
    }
    image = d / "one.img"
    for op, (packet, new) in ops.items():
        for at in range(60):
            shutil.copyfile(base, image)
            count = [-1]

            def fault(w, _at, n, count=count):
                if w or count[0] < 0:
                    return False
                count[0] -= 1
                return count[0] < 0

            with Faults(fault):
                b = start(image, driver, profile)
                p = Packets(b)
                try:
                    for i in range(24):
                        b.list_dir_path(f"/FILL/D{i}")  # takes the buffers
                    count[0] = at
                    if packet[0] == NEW_FILE:
                        fh, result = p.open(packet[1], NEW_FILE)
                    else:
                        fh, result = None, p.result(*packet)
                    failed, count[0] = count[0] < 0, -1
                    if fh:
                        assert write(b, fh, b"new") == (3, 0)
                        assert p.send(CLOSE, arg(b, fh))[0]
                    assert result == "ok" or (failed and result == 225), (op, at, result)
                    want = new if result == "ok" else old
                    protected = p.try_open("probe", NEW_FILE) == 214  # the FAT was unreadable
                    assert not protected or result == 225, (op, at)
                    if not protected:
                        assert state(b, p) == want, (op, at, result)
                        b.shutdown_handler()
                finally:
                    b.close()
            clear_dirty(image, profile)
            check(image, profile)
            b = start(image, driver, profile)
            p = Packets(b)
            try:
                assert state(b, p) == want, (op, at, result, "mounted again")
                if op == "label":
                    name = b.volume_name()
                    assert (name == "OTHER") == (result == "ok"), (at, result, name)
            finally:
                b.close()
            if not failed:
                break
        else:
            raise AssertionError(f"{op}: more reads than expected")


def grow_loop(driver, d, profile):
    """SetFileSize does not take the start of a file, to which its damaged chain leads back, as clusters behind the end."""
    image = d / "loop.img"
    if profile == "exfat":
        with ex.mkfs(image, 16 << 20, "LOOP", cluster_kib=1) as x:
            x.add_file("FILE", b"a" * 4 * x.cluster_size, contiguous=False)
            chain = x.chain(x.walk()["FILE"].first)
            x.fat_set(chain[3], chain[0])
            size = x.cluster_size
    else:
        size = by_hand(image, {"FILE": ([5, 6, 7, 8], 4)}, profile)
        link(image, {8: 5})
    b = start(image, driver, profile)
    p = Packets(b)
    try:
        with p.handles("FILE", READ_WRITE) as (fh,):
            for clusters in (6, 9):
                result = p.send(SET_FILE_SIZE, arg(b, fh), clusters * size, BEGINNING)
                assert result == (-1, 225), result  # not a DOS disk
            assert len(p.content("FILE")) == 4 * size
    finally:
        b.close()


def read_after_write_error(driver, d, profile):
    """After a write error everything can still be read."""
    b, image = volume(d, driver, profile)
    p = Packets(b)
    data = data_start(image, profile) + (15360 if profile == "exfat" else 0)
    count = [1]

    def fault(w, at, n):
        if w and at >= data and count[0]:
            count[0] -= 1
            return True
        return False

    with Faults(fault) as f:
        f.armed = False
        try:
            for i in range(8):
                p.put(f"F{i}", bytes([65 + i]) * 700)
            p.put("BIG", b"B" * 40000)
            b.flush_volume()
            with p.handles("BIG", READ_WRITE) as (fh,):
                f.armed = True
                for i in range(6):
                    p.seek(fh, 6000 * i + 5)
                    write(b, fh, b"w" * 10)
                p.send(FLUSH)
                assert not count[0]
                for i in range(8):
                    with p.handles(f"F{i}", OLD_FILE) as (small,):
                        assert read(b, small, 700) == ((700, 0), bytes([65 + i]) * 700), i
        finally:
            b.close()


def links_outside(driver, d, profile):
    """A chain that leads to cluster 1 or behind the last cluster ends there: nothing outside of the file changes."""
    first = {"FILE": ([5, 6], 4), "OTHER": ([*range(10, 40)], 30)}
    for target in (1, "last+1", "last+3000", 0xFFF0 if profile == "fat16_32m" else 0x0FFFFFF0):
        image = d / f"links{target}.img"
        cluster = by_hand(image, first, profile)
        v = inspect_image(image)
        last = v.cluster_count + 1
        value = last + int(target[5:]) if isinstance(target, str) else target
        link(image, {6: value})
        end = v.total_sectors * 512
        with image.open("r+b") as f:
            f.seek(end)
            f.write(b"BEHIND  " * (1 << 18))
        clean = image.read_bytes()
        larger = SimpleNamespace(total_sectors=len(clean) // 512, fat_bits=v.fat_bits)
        for case in ("read", "write", "resize", "delete"):
            image.write_bytes(clean)
            b = RawFatBridge(image, driver, volume=larger)
            p = Packets(b)
            try:
                what = (profile, target, case)
                if case == "delete":
                    assert p.result(DELETE, 0, "FILE") == "ok", what
                else:
                    with p.handles("FILE", READ_WRITE) as (fh,):
                        if case == "read":
                            got = read(b, fh, 4 * cluster)
                            assert got == ((2 * cluster, 225), bytes(words([5, 6], cluster))), what
                        elif case == "write":
                            done = write(b, fh, b"W" * 4 * cluster)
                            assert done == (2 * cluster, 225), what
                        else:
                            assert p.resize(fh, 100) == 100, what
                p.put("NEW", b"n" * 9000)
                assert p.content("OTHER") == words(range(10, 40), cluster), what
                names = ["NEW", "OTHER"] if case == "delete" else ["FILE", "NEW", "OTHER"]
                assert sorted(p.names()) == names, what
                b.shutdown_handler()
            finally:
                b.close()
            with image.open("rb") as f:
                f.seek(end)
                assert f.read() == clean[end:], what


def free_twice(driver, d, profile):
    """Deleting a chain that leads back into itself, or two files with a common tail, counts each cluster once."""
    image = d / "twice.img"
    files = {"LOOP": ([*range(5, 25)], 20), "ONE": ([*range(30, 50)], 20)}
    by_hand(image, files | {"TWO": ([*range(60, 70)], 30)}, profile)
    link(image, {24: 10, 69: 40})
    b = RawFatBridge(image, driver)
    p = Packets(b)
    try:
        b.packet(FLUSH)
        taken = used(b)
        for name in ("LOOP", "ONE", "TWO"):
            assert p.result(DELETE, 0, name) == "ok"
        assert taken - used(b) == 50 * inspect_image(image).sectors_per_cluster, profile
        b.shutdown_handler()
    finally:
        b.close()


def bitmap_unreadable(driver, d):
    """SetFileSize that can not read the allocation bitmap of exFAT fails and changes nothing."""
    image = d / "bitmap.img"
    with ex.mkfs(image, 64 << 20, "BITMAP", cluster_kib=1) as x:
        bitmap = x.cluster_offset(x.bitmap_first)
        x.add_file("FILE", b"a" * 3000)
    with Faults(lambda w, at, n: not w and bitmap + 512 <= at < bitmap + 8192) as f:
        f.armed = False
        b = bridge(image, driver)
        p = Packets(b)
        try:
            with p.handles("FILE", READ_WRITE) as (fh,), p.handles("EMPTY", NEW_FILE) as (empty,):
                taken = used(b)
                f.armed = True
                for handle in (fh, empty):
                    size = p.send(SET_FILE_SIZE, arg(b, handle), 6 << 20, BEGINNING)
                    assert size[0] in (-1, 0xFFFFFFFF) and size[1] == 225, size
                f.armed = False
                assert used(b) == taken
                assert write(b, fh, b"b") == (1, 0)
            p.put("NEW", b"n" * 5000)
            assert p.content("FILE") == b"b" + b"a" * 2999
            b.shutdown_handler()
        finally:
            b.close()
    check(image, "exfat")


def scandisk_with_open_file(driver, d):
    """!scandisk refuses to repair files that are open: 202, object in use."""
    image = d / "open.img"
    one, two = [*range(2, 402)], [*range(500, 600)]
    by_hand(image, {"AAA": (one, 400), "BBB": (two + one[200:], 300)})
    b = RawFatBridge(image, driver)
    p = Packets(b)
    try:
        with p.handles("BBB", OLD_FILE):
            assert p.result(SET_COMMENT, 0, 0, "AAA", "!scandisk") == 202
        assert p.result(SET_COMMENT, 0, 0, "AAA", "!scandisk") == "ok"
    finally:
        b.close()


def close_after_swap(driver, d):
    """A file of the first card that is open when the second one is mounted leaves the second one alone: !scandisk works there, Close returns 218, device not mounted."""
    images = [d / "first.img", d / "second.img"]
    by_hand(images[0], {"FILE": ([2, 3], 2)})
    by_hand(images[1], {"PRECIOUS": ([7, 8, 9], 3)})
    root = data_start(images[1], "fat16_32m")
    with images[1].open("r+b") as f:
        for at in (43, root):  # another label and serial number
            f.seek(at)
            f.write(b"OTHERCARD  ")
        f.seek(39)
        f.write(b"\x11\x22\x33\x44")
        f.seek(root)
        entries = f.read(512)
    control = media.MediaControl()
    media._active = control
    b = None
    try:
        b = media.MediaBridge(images[0], driver)
        p = Packets(b)
        fh, _ = p.open("FILE", READ_WRITE)
        assert write(b, fh, b"z" * 300) == (300, 0)
        p.send(FLUSH)
        control.present = False
        control.generation += 1
        control.deliver_interrupt(b)
        p.result(8, 0, "FILE", 0xFFFFFFFE)  # the handler sees the empty slot
        control.insert(b, images[1])
        b.finish_background()
        assert p.result(SET_COMMENT, 0, 0, "PRECIOUS", "!scandisk") == "ok"
        assert p.send(CLOSE, arg(b, fh)) == (0, 218)
        assert p.names() == ["PRECIOUS"]
        b.shutdown_handler()
    finally:
        media._active = None
        if b:
            b.close()
    with images[1].open("rb") as f:
        f.seek(root)
        assert f.read(512) == entries


def nearly_4_gbytes(driver, d):
    """FAT32 files end at 4 GBytes less one byte: a write stops there, and such a file can be cut."""
    top = 2**32 - 1
    cluster = 32768
    for size in (top, top - 9, 2**32 - cluster):
        image = d / "big.img"
        mkfs(image, 32, 6144, cluster // 512)
        v = inspect_image(image)
        count = -(-size // cluster)
        with image.open("r+b") as f:
            for copy in range(v.fat_count):
                f.seek((v.reserved_sectors + copy * v.sectors_per_fat) * 512 + 12)
                f.write(struct.pack(f"<{count}I", *range(4, 3 + count), 0x0FFFFFFF))
            root = (v.reserved_sectors + v.fat_count * v.sectors_per_fat) * 512
            f.seek(root + 32)
            f.write(struct.pack("<11sB8xH4xHI", b"BIG     BIN", 0x20, 0, 3, size))
            f.seek(root + cluster)
            f.write(b"start")
            f.seek(v.fsinfo[0][0] * 512 + 488)
            f.write(struct.pack("<II", v.free_clusters - count, 3 + count))
        b = RawFatBridge(image, driver)
        p = Packets(b)
        try:
            empty = used(b) - count * v.sectors_per_cluster
            with p.handles("BIG.BIN", READ_WRITE) as (fh,):
                p.seek(fh, 0, END)
                assert write(b, fh, b"e" * 40000) == (top - size, 221), size  # disk is full
                assert write(b, fh, b"e") == (0, 221), size
                p.seek(fh, 0)
                assert read(b, fh, 5)[1] == b"start", size
                assert p.resize(fh, 0xC0000000) & 0xFFFFFFFF == 0xC0000000, size
                assert used(b) - empty == 0xC0000000 // 512, size
                assert p.send(SET_FILE_SIZE, arg(b, fh), -5 & 0xFFFFFFFF, BEGINNING)[1] == 219
                assert p.resize(fh, 100000) == 100000, size
                assert used(b) - empty == 4 * v.sectors_per_cluster, size
            b.shutdown_handler()
        finally:
            b.close()
        check(image, "fat32")
        image.unlink()


def beyond_4_gbytes(driver, d):
    """exFAT: after a failed read beyond 4 GBytes the handle goes on at the same place."""
    image = d / "beyond.img"
    at, blob = 5 << 30, random.Random(5).randbytes(5000)
    with ex.mkfs(image, 8 << 30, "BEYOND", cluster_kib=256) as x:
        x.add_file(
            "BIG", size=6 << 30, fat_chain=True, fill=[(at, blob), (at - (4 << 30), b"low" * 2000)]
        )
    with Faults(lambda w, at, n: not w) as f:
        f.armed = False
        b = bridge(image, driver)
        p = Packets(b)
        try:
            with p.handles("BIG", OLD_FILE) as (fh,):
                p.seek(fh, -(1 << 30) & 0xFFFFFFFF, END)
                f.armed = True
                assert read(b, fh, 5000)[0][1] == 225
                f.armed = False
                assert read(b, fh, 5000) == ((5000, 0), blob)
        finally:
            b.close()


def errors_in_a_dump(driver, d, profile):
    """The state debug95 asks for keeps the last DOS error, the failed read and the write fault."""
    b, _ = volume(d, driver, profile)
    p = Packets(b)
    layout = parse_debug95.Layout(parse_debug95.VARS)

    def shown():
        at, error = p.send(1007, 0)  # what debug95 sends
        assert at and not error
        path = d / "state.dump"
        path.write_bytes(bytes(b.mem.r_block(at, b.mem.r32(at))))
        dump = parse_debug95.Dump(path, layout)
        assert not dump.warnings()
        return {s.label: dump.show(s)[0] for s in layout.shows}

    try:
        p.put("FILE", b"f" * 200000)
        b.flush_volume()
        state = shown()
        assert state["last DOS error"] == "none", state
        assert state["buffers"] == "5", state
        assert p.open("MISSING", OLD_FILE)[1] == 205
        assert b.list_dir_path("/")  # ends with 232
        assert shown()["last DOS error"].startswith("205 "), shown()
        packet64(b, 8002, 0)  # an invalid handle, on FAT an unknown packet
        code = "211 " if profile == "exfat" else "209 "
        assert shown()["last DOS error"].startswith(code), shown()
        if profile in ("fat12_1440", "fat16_32m"):
            files = iter(range(600))
            while (got := p.try_open(f"F{next(files)}", NEW_FILE)) == "ok":
                pass
            assert got == 232, got  # the root directory is full
            assert shown()["last DOS error"].startswith("232 "), shown()
        locks = Records(p)
        with p.handles("FILE", READ_WRITE, READ_WRITE) as (one, two):
            assert locks.lock(one, 0, 5, EXCLUSIVE) == "ok"
            assert locks.lock(two, 0, 5, EXCLUSIVE, 25) == 242  # answered by the timer
            assert shown()["last DOS error"].startswith("242 "), shown()
        with p.handles("FILE", OLD_FILE) as (fh,):
            p.seek(fh, 100000)
            with Faults(lambda w, o, n: not w):
                assert read(b, fh, 50000)[0] == (-1, 225)
            state = shown()
        assert state["last DOS error"].startswith("225 "), state
        assert state["last read"].startswith("20 ") and state["failed reads"] == "1", state
        assert state["write fault"] == "no", state
        with Faults(lambda w, o, n: w):
            p.send(DELETE, 0, "FILE")
            p.send(FLUSH)
        state = shown()
        assert state["write fault"] == "yes" and state["state"] == "write protected", state
    finally:
        b.close()


ONCE = (
    beyond_4_gbytes,
    odd_buffer,
    fat_unreadable,
    bitmap_unreadable,
    scandisk_with_open_file,
    entry_set_half_read,
    close_after_swap,
    nearly_4_gbytes,
)
EACH = {
    errors_in_a_dump: PROFILES,
    failed_append: PROFILES,
    failed_close: PROFILES,
    close_error_keeps_others: PROFILES,
    cut_before_failed_close: PROFILES,
    grow_loop: ("fat16_32m", "fat32_128m", "exfat"),
    read_after_write_error: PROFILES,
    links_outside: ("fat16_32m", "fat32_128m"),
    free_twice: ("fat16_32m", "fat32_128m"),
}


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    ap.add_argument("--only", help="part of the name of a case")
    ap.add_argument("--keep-going", action="store_true", help="report every case that fails")
    args = ap.parse_args()
    cases = [(case, ()) for case in ONCE]
    cases += [(case, (profile,)) for case, profiles in EACH.items() for profile in profiles]
    # files in a directory, so that the entries of the next one lie in two blocks or clusters
    cases += [
        (one_unreadable_block, (p, n))
        for p in PROFILES
        for n in ((4, 5) if p == "exfat" else (9, 10))
    ]
    failed = False
    for case, how in cases:
        name = " ".join((case.__name__, *map(str, how)))
        if args.only and args.only not in name:
            continue
        try:
            with dirty_memory(), tempfile.TemporaryDirectory() as d:
                case(args.driver, Path(d), *how)
        except AssertionError as error:
            if not args.keep_going:
                raise
            failed = True
            print(f"{name}: FAILED {str(error)[:150]}", flush=True)
        else:
            print(f"{name}: ok", flush=True)
    raise SystemExit(failed)


if __name__ == "__main__":
    main()
