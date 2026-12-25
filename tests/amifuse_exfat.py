#!/usr/bin/env python3
"""exFAT images mounted by the built handler: volume name, directory listings, sizes and file contents are compared with the Python oracle in exfat_image.py.

Status: handler-in-the-loop tier. Needs amifuse, exfatprogs and the built handler (make fat95-020).
Run: python3 tests/amifuse_exfat.py"""

import argparse
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
from amifuse_bridge import RawFatBridge
import exfat_image as ex
from toolchain import ROOT


def payload(size, seed):
    import random

    return random.Random(seed).randbytes(size)


def bridge(image, driver):
    total = image.stat().st_size // 512
    return RawFatBridge(image, driver, volume=SimpleNamespace(total_sectors=total, fat_bits=0))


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


CASES = [case_mount_and_read, case_free_space, case_large_file, case_cluster_sizes, case_far_fat]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    args = ap.parse_args()
    for case in CASES:
        case(args.driver)
        print(f"{case.__name__}: ok")


if __name__ == "__main__":
    sys.exit(main())
