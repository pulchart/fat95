#!/usr/bin/env python3
"""What DOS packets answer for names longer than 104 characters, paths through a file, shared opens and record locks. Two file handles on one file, each write, read, seek and resize checked against a model, also when one handle grows the file behind the other. fsck.fat or fsck.exfat checks the volume afterwards, on FAT12, FAT16, FAT32 and exFAT.

Status: handler-in-the-loop tier. Needs amifuse, dosfstools, exfatprogs and the built handler (make fat95-020).
Run: python3 tests/amifuse_dosrules.py"""

import argparse
import contextlib
from pathlib import Path
import random
import tempfile
from amifuse.fuse_fs import HandlerBridge
from amifuse_bridge import RawFatBridge, dirty_memory
from amifuse_exfat import bridge
from amifuse_images import create_image, verify_image
from amifuse_suite import payload
import exfat_image as ex
from toolchain import ROOT

LOCATE, DELETE, RENAME, CREATE_DIR = 8, 16, 17, 22
READ_WRITE, OLD_FILE, NEW_FILE = 1004, 1005, 1006
CLOSE, SEEK, SET_FILE_SIZE = 1007, 1008, 1022
LOCK_RECORD, FREE_RECORD = 2008, 2009
EXCLUSIVE, EXCLUSIVE_NOW, SHARE, SHARE_NOW = range(4)
RECORDLOCKING = True  # what the handler is built with
SHARED = 0xFFFFFFFE
BEGINNING, END = 0xFFFFFFFF, 1
LONGEST = 104  # characters of a name, MAXNAMELEN


class Packets:
    """DOS packets with paths from the root; a failure gives the DOS error."""

    def __init__(self, bridge):
        self.b = bridge

    def send(self, kind, *args):
        b = self.b
        args = [b._alloc_bstr(a)[1] if isinstance(a, str) else a for a in args]
        return b._answer(b.launcher.send_packet(b.state, kind, args), f"packet {kind}")

    def open(self, name, mode):
        """The file handle and "ok", or None and the error."""
        fh = self.b._alloc_fh()
        res = self.send(mode, fh >> 2, 0, name)
        if res[0]:
            return fh, "ok"
        self.b._free_fh(fh)
        return None, res[1]

    def try_open(self, name, mode):
        fh, res = self.open(name, mode)
        if fh:
            self.b.close_file(fh)
        return res

    def result(self, kind, *args):
        """ "ok" or the DOS error; a returned lock is freed."""
        res = self.send(kind, *args)
        if res[0] and kind in (LOCATE, CREATE_DIR):
            self.b.free_lock(res[0])
        return "ok" if res[0] else res[1]

    def names(self):
        return sorted(e["name"] for e in self.b.list_dir_path("/"))

    @contextlib.contextmanager
    def handles(self, name, *modes):
        opened = []
        try:
            for mode in modes:
                fh, res = self.open(name, mode)
                assert fh, (name, mode, res)
                opened.append(fh)
            yield opened
        finally:
            for fh in opened:
                self.b.close_file(fh)

    def put(self, name, data):
        with self.handles(name, NEW_FILE) as (fh,):
            assert not data or self.write(fh, data) == len(data), name

    def content(self, name):
        with self.handles(name, OLD_FILE) as (fh,):
            data = b""
            while part := self.b.read_handle(fh, 65536):
                data += part
            return data

    def write(self, fh, data):
        return self.b._write_packets(fh, data)[0]

    def seek(self, fh, offset, mode=BEGINNING):
        return self.send(SEEK, self.b.mem.r32(fh + 36), offset, mode)

    def resize(self, fh, size):
        return self.send(SET_FILE_SIZE, self.b.mem.r32(fh + 36), size, BEGINNING)[0]


def names_too_long(p):
    """A name over 104 characters is refused with error 210, invalid component name, where it would be created and 205, object not found, on a lookup, and never reaches the entry of its first characters."""
    folder, file = "d" * LONGEST, "f" * LONGEST
    assert p.result(CREATE_DIR, 0, folder) == "ok"
    p.put(file, b"victim")
    p.put("other", b"other")
    listed = p.names()
    for extra in (1, 3, 4, 100):
        d, f = folder + "d" * extra, file + "f" * extra
        for path in (f, "Volume:" + f, folder + "/" + f):
            for mode in (NEW_FILE, READ_WRITE):
                assert p.try_open(path, mode) == 210, (len(f), mode)
            assert p.result(RENAME, 0, "other", 0, path) == 210, len(f)
            assert p.result(CREATE_DIR, 0, path) == 210, len(f)
            assert p.result(CREATE_DIR, 0, path + "/") == 210, len(f)
            assert p.result(LOCATE, 0, path, SHARED) == 205, len(f)
            assert p.try_open(path, OLD_FILE) == 205, len(f)
            assert p.result(DELETE, 0, path) == 205, len(f)
            assert p.result(RENAME, 0, path, 0, "x") == 205, len(f)
        assert p.result(LOCATE, 0, d, SHARED) == 205, len(d)
        assert p.try_open(d + "/x", NEW_FILE) == 205, len(d)
        assert p.result(CREATE_DIR, 0, d + "/" + f) == 205, len(d)
        assert p.names() == listed, len(f)
        assert p.content(file) == b"victim", len(f)
    assert p.content("v" * 150 + ":" + file) == b"victim"
    return {file: b"victim"}


def path_through_file(p):
    """A file in the middle of a path is the wrong type, 212, a missing directory is not found, 205."""
    p.put("blocker", b"blocker")
    for path, error in (("blocker/sub", 212), ("nodir/sub", 205)):
        assert p.result(CREATE_DIR, 0, path) == error, path
        assert p.result(LOCATE, 0, path, SHARED) == error, path
        assert p.result(DELETE, 0, path) == error, path
        assert p.result(RENAME, 0, path, 0, "x") == error, path
        assert p.result(RENAME, 0, "blocker", 0, path) == error, path
        for mode in (OLD_FILE, READ_WRITE, NEW_FILE):
            assert p.try_open(path, mode) == error, (path, mode)
    assert p.content("blocker") == b"blocker"


def shared_opens(p):
    """MODE_OLDFILE and MODE_READWRITE share a file, MODE_NEWFILE beside either fails with 202, object in use."""
    p.put("shared", b"shared")
    modes = (OLD_FILE, READ_WRITE, NEW_FILE)
    for first, second in ((a, b) for a in modes for b in modes):
        with p.handles("shared", first):
            want = 202 if NEW_FILE in (first, second) else "ok"
            assert p.try_open("shared", second) == want, (first, second)


class Records:
    """Record lock packets; a reply that comes while another one is awaited is kept."""

    def __init__(self, packets):
        self.b = packets.b
        self.answers = {}

    def ask(self, kind, fh, *args):
        b = self.b
        return b.launcher.send_packet(b.state, kind, [b.mem.r32(fh + 36), *args])[0]

    def answer(self, pkt):
        """ "ok", the DOS error or "waits"."""
        while pkt not in self.answers:
            replies = HandlerBridge._run_until_replies(self.b)
            assert not self.b.state.crashed, self.b.snapshot()
            if not replies:
                return "waits"
            for _, reply, res1, res2 in replies:
                self.answers[reply] = "ok" if res1 else res2
        return self.answers.pop(pkt)

    def wait(self, fh, offset, length, mode, ticks):
        return self.ask(LOCK_RECORD, fh, offset, length, mode, ticks)

    def lock(self, fh, offset, length, mode, ticks=0):
        return self.answer(self.wait(fh, offset, length, mode, ticks))

    def unlock(self, fh, offset, length):
        return self.answer(self.ask(FREE_RECORD, fh, offset, length))

    def close(self, fh):
        return self.answer(self.ask(CLOSE, fh))


def no_record_locks(p):
    """A handler built with RECORDLOCKING=0 does not know the packets, 209, action not known."""
    r = Records(p)
    p.put("records", b"0123456789")
    fh = p.open("records", READ_WRITE)[0]
    assert r.lock(fh, 0, 5, EXCLUSIVE_NOW) == 209
    assert r.unlock(fh, 0, 5) == 209
    assert r.close(fh) == "ok"


def record_locks(p):
    """Record locks of two handles exclude each other, 241, lock collision, those of one handle nest, and a close gives them back."""
    r, minute = Records(p), 60 * 50
    p.put("records", b"0123456789" * 10)
    p.put("others", b"x")
    one, two, three = (p.open("records", m)[0] for m in (READ_WRITE, READ_WRITE, OLD_FILE))
    other = p.open("others", READ_WRITE)[0]

    assert r.lock(one, 0, 5, EXCLUSIVE_NOW) == "ok"
    assert r.lock(two, 0, 5, SHARE_NOW) == 241
    assert r.lock(two, 4, 10, EXCLUSIVE_NOW) == 241
    assert r.lock(two, 5, 5, EXCLUSIVE_NOW) == "ok"
    assert r.lock(three, 0, 0xFFFFFFFF, SHARE_NOW) == 241
    assert r.lock(other, 0, 5, EXCLUSIVE_NOW) == "ok"
    assert r.unlock(two, 0, 5) == 240  # record not locked
    assert r.unlock(one, 0, 4) == 240
    assert r.unlock(one, 0, 5) == "ok"
    assert r.unlock(one, 0, 5) == 240
    assert r.lock(two, 0, 5, EXCLUSIVE_NOW) == "ok"
    assert (r.unlock(two, 0, 5), r.unlock(two, 5, 5)) == ("ok", "ok")

    assert (r.lock(one, 0, 5, SHARE_NOW), r.lock(two, 0, 5, SHARE_NOW)) == ("ok", "ok")
    assert r.lock(three, 0, 5, EXCLUSIVE_NOW) == 241
    assert (r.unlock(one, 0, 5), r.unlock(two, 0, 5)) == ("ok", "ok")

    assert [r.lock(one, 0, 5, EXCLUSIVE_NOW) for _ in range(2)] == ["ok", "ok"]
    assert (r.unlock(one, 0, 5), r.lock(two, 0, 5, EXCLUSIVE_NOW)) == ("ok", 241)
    assert (r.unlock(one, 0, 5), r.lock(two, 0, 5, EXCLUSIVE_NOW)) == ("ok", "ok")
    assert r.unlock(two, 0, 5) == "ok"

    assert r.lock(one, 0xFFFFFFF0, 0x100, EXCLUSIVE_NOW) == "ok"  # past 32 bits
    assert r.lock(two, 0, 5, EXCLUSIVE_NOW) == "ok"
    assert r.lock(two, 0xFFFFFFFF, 1, EXCLUSIVE_NOW) == 241
    assert (r.unlock(one, 0xFFFFFFF0, 0x100), r.unlock(two, 0, 5)) == ("ok", "ok")
    assert r.lock(one, 0, 5, 4) == 115  # bad number

    assert r.lock(one, 0, 5, EXCLUSIVE) == "ok"
    assert r.lock(two, 0, 5, EXCLUSIVE) == 242  # lock timeout
    assert r.lock(two, 0, 5, SHARE, 25) == 242
    assert r.unlock(two, 0, 5) == 240
    waits = [r.wait(two, 0, 5, SHARE, minute), r.wait(three, 2, 5, SHARE, minute)]
    assert [r.answer(w) for w in waits] == ["waits", "waits"]
    assert p.b.read_handle(two, 5) == b"01234"  # other packets are served
    assert r.unlock(one, 0, 5) == "ok"
    assert [r.answer(w) for w in waits] == ["ok", "ok"]
    assert r.lock(one, 0, 5, EXCLUSIVE_NOW) == 241
    wait = r.wait(one, 0, 5, EXCLUSIVE, minute)
    assert (r.answer(wait), r.unlock(two, 0, 5), r.answer(wait)) == ("waits", "ok", "waits")
    assert (r.unlock(three, 2, 5), r.answer(wait)) == ("ok", "ok")

    wait = r.wait(two, 0, 5, EXCLUSIVE, minute)
    assert (r.answer(wait), r.close(one), r.answer(wait)) == ("waits", "ok", "ok")
    wait = r.wait(three, 0, 5, EXCLUSIVE, minute)
    assert (r.answer(wait), r.close(three), r.answer(wait)) == ("waits", "ok", 241)
    assert (r.unlock(two, 0, 5), r.close(two), r.close(other)) == ("ok", "ok", "ok")


def grown_behind(p, cluster):
    """A handle at the end of the file reads, writes and seeks right after another one appended, from an empty file, inside a cluster and on a cluster boundary."""
    first, second = payload(cluster + 700, 1), payload(300, 2)
    for start in (0, 100, cluster, 2 * cluster):
        base = payload(start, 3)
        for step in ("read", "write", "seek"):
            name = f"{step}{start}"
            p.put(name, base)
            with p.handles(name, OLD_FILE, OLD_FILE) as (one, two):
                p.seek(one, 0, END)
                p.seek(two, 0, END)
                assert p.write(two, first) == len(first), name
                want = base + first
                if step == "read":
                    assert p.b.read_handle(one, 5000) == want[start : start + 5000], name
                elif step == "write":
                    assert p.write(one, second) == len(second), name
                    want = base + second + first[len(second) :]
                else:
                    assert p.seek(one, 0, END)[0] == start, name
                    assert p.write(one, second) == len(second), name
                    want += second
            assert p.content(name) == want, name


def seek_from_empty(p, cluster):
    """A handle opened on an empty file seeks to the end inside the first cluster and appends there."""
    base, more = payload(cluster - 100, 7), payload(300, 8)
    p.put("empty", b"")
    with p.handles("empty", OLD_FILE, OLD_FILE) as (one, two):
        assert p.write(two, base) == len(base)
        p.seek(one, 0, END)
        assert p.write(one, more) == len(more)
    assert p.content("empty") == base + more


def resized_from_empty(p, cluster):
    """Two handles opened on an empty file both make it longer with SetFileSize, every byte is there afterwards."""
    size = 3 * cluster
    p.put("grown", b"")
    with p.handles("grown", OLD_FILE, OLD_FILE) as (one, two):
        assert p.write(one, b"0123456789") == 10
        assert p.resize(one, 100) == 100
        p.seek(two, 0, END)
        assert p.resize(two, size) == size
        p.seek(two, size - 5)
        assert p.write(two, b"abcde") == 5
        p.seek(one, 0)
        data = p.b.read_handle(one, size + 1)
    assert (len(data), data[:10], data[-5:]) == (size, b"0123456789", b"abcde")


def resized_behind(p, cluster):
    """A handle keeps its place when another one appends to the file and then resizes it."""
    base, first, second = payload(cluster, 4), payload(100, 5), payload(50, 6)
    p.put("resized", base)
    with p.handles("resized", OLD_FILE, OLD_FILE) as (one, two):
        p.seek(one, 0, END)
        p.seek(two, 0, END)
        assert p.write(two, first) == len(first)
        assert p.resize(two, 4 * cluster) == 4 * cluster
        assert p.b.read_handle(one, len(first)) == first
        p.seek(one, cluster)
        assert p.write(one, second) == len(second)
        assert p.resize(two, cluster + len(first)) == cluster + len(first)
    assert p.content("resized") == base + second + first[len(second) :]


def two_writers(p, seed):
    """Random steps on two handles; the file matches the model all the way."""
    rnd, name = random.Random(seed), f"two{seed}"
    p.put(name, b"")
    model, pos = bytearray(), [0, 0]
    with p.handles(name, READ_WRITE, READ_WRITE) as fhs:
        for step in range(200):
            h, k, where = rnd.randrange(2), rnd.random(), (name, step)
            if k < 0.5:
                data = rnd.randbytes(rnd.choice((1, 100, 512, 3000, 9000)))
                assert p.write(fhs[h], data) == len(data), where
                model[pos[h] : pos[h] + len(data)] = data
                pos[h] += len(data)
            elif k < 0.7:
                to = rnd.choice((rnd.randrange(len(model) + 1), len(model)))
                assert p.seek(fhs[h], to)[0] == pos[h], where
                pos[h] = to
            elif k < 0.85:
                size = rnd.choice((10, 600, 5000))
                got = p.b.read_handle(fhs[h], size)
                assert got == bytes(model[pos[h] : pos[h] + size]), where
                pos[h] += len(got)
            elif model:  # the other handle never ends up behind the end
                size = max(rnd.randrange(len(model)), pos[1 - h])
                assert p.resize(fhs[h], size) == size, where
                del model[size:]
                pos[h] = min(pos[h], size)
            if step % 10 == 9:
                assert p.content(name) == bytes(model), where
    return name, bytes(model)


def run(b, cluster):
    p = Packets(b)
    written = names_too_long(p)
    path_through_file(p)
    shared_opens(p)
    (record_locks if RECORDLOCKING else no_record_locks)(p)
    grown_behind(p, cluster)
    seek_from_empty(p, cluster)
    resized_from_empty(p, cluster)
    resized_behind(p, cluster)
    return written | dict(two_writers(p, seed) for seed in range(6))


def case(driver, profile):
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "disk.img"
        cluster = create_image(image, profile).cluster_size
        b = RawFatBridge(image, driver)
        try:
            written = run(b, cluster)
            b.shutdown_handler()
        finally:
            b.close()
        verify_image(image, written)


def three_handles(p, name):
    """Three handles at the end of a file on a cluster boundary, one appends, one reads, one writes over."""
    first, second = payload(5000, 9), payload(300, 10)
    with p.handles(name, OLD_FILE, OLD_FILE, OLD_FILE) as (one, two, three):
        for fh in (one, two, three):
            p.seek(fh, 0, END)
        assert p.write(two, first) == len(first), name
        assert p.b.read_handle(one, 6000) == first, name
        assert p.write(three, second) == len(second), name
        p.seek(one, -len(first) & 0xFFFFFFFF, 0)
        assert p.b.read_handle(one, 6000) == second + first[len(second) :], name


def case_exfat(driver):
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "disk.img"
        with ex.mkfs(image, 9 * 1024**3, "RULES", cluster_kib=4) as v:
            v.add_file("big", size=4 * 1024**3 + 65536)
            v.add_file("chain", size=65536, contiguous=False)
            cluster = v.cluster_size
        b = bridge(image, driver)
        replies = b._run_until_replies
        b._run_until_replies = lambda *args, **kw: replies(
            *args, **{"max_iters": 2000, "cycles": 2_000_000, **kw}
        )
        try:
            p = Packets(b)
            three_handles(p, "big")  # contiguous, past 4 GiB
            three_handles(p, "chain")
            written = run(b, cluster)
            b.shutdown_handler()
        finally:
            b.close()
        ok, report = ex.fsck(image)
        assert ok, report
        with ex.ExFat(image) as v:
            tree = v.walk()
            for name, data in written.items():
                assert v.read_file(tree[name]) == data, name


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    ap.add_argument(
        "--no-recordlocking", action="store_true", help="the handler is built with RECORDLOCKING=0"
    )
    args = ap.parse_args()
    global RECORDLOCKING
    RECORDLOCKING = not args.no_recordlocking
    with dirty_memory():
        for profile in ("fat12_1440", "fat16_32m", "fat32_128m"):
            case(args.driver, profile)
            print(f"dos rules {profile}: ok")
        case_exfat(args.driver)
        print("dos rules exfat: ok")


if __name__ == "__main__":
    main()
