#!/usr/bin/env python3
"""Two file handles on one file, each write, read, seek and resize checked against a model, also when one handle grows the file behind the other. fsck.fat checks the volume afterwards, on FAT12, FAT16 and FAT32.

Status: handler-in-the-loop tier. Needs amifuse, dosfstools and the built handler (make fat95-020).
Run: python3 tests/amifuse_dosrules.py"""

import argparse
import contextlib
from pathlib import Path
import random
import tempfile
from amifuse_bridge import RawFatBridge, dirty_memory
from amifuse_images import create_image, verify_image
from amifuse_suite import payload
from toolchain import ROOT

LOCATE, DELETE, RENAME, CREATE_DIR = 8, 16, 17, 22
READ_WRITE, OLD_FILE, NEW_FILE = 1004, 1005, 1006
SEEK, SET_FILE_SIZE = 1008, 1022
SHARED = 0xFFFFFFFE
BEGINNING, CURRENT, END = 0xFFFFFFFF, 0, 1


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
    grown_behind(p, cluster)
    seek_from_empty(p, cluster)
    resized_from_empty(p, cluster)
    resized_behind(p, cluster)
    return dict(two_writers(p, seed) for seed in range(6))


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


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    args = ap.parse_args()
    with dirty_memory():
        for profile in ("fat12_1440", "fat16_32m", "fat32_128m"):
            case(args.driver, profile)
            print(f"dos rules {profile}: ok")


if __name__ == "__main__":
    main()
