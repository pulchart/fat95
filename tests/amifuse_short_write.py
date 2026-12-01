#!/usr/bin/env python3
"""A write that runs into disk full writes what fits; after a delete frees space the same handle writes on, and the file holds both parts in order on FAT12, FAT16 and FAT32. fsck.fat and mtools read the result back.

Status: handler-in-the-loop tier. Needs amifuse, dosfstools, mtools and the built handler (make fat95-020).
Run: python3 tests/amifuse_short_write.py"""

import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from amifuse_bridge import RawFatBridge, dirty_memory, okay
from amifuse_images import create_image, verify_image
from amifuse_suite import payload
from toolchain import ROOT

FREE = 3  # clusters left free next to the filler


def case(driver, profile):
    """Fill the volume up to FREE clusters, write more than fits, delete the filler, write the rest."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "disk.img"
        volume = create_image(image, profile)
        size = volume.cluster_size
        filler = Path(d) / "filler.bin"
        filler.write_bytes(bytes((volume.free_clusters - FREE) * size))
        subprocess.run(
            ["mcopy", "-i", str(image), str(filler), "::/FILLER.BIN"],
            check=True,
            capture_output=True,
            timeout=60,
        )
        data = payload(size * (FREE + 2), 7)
        b = RawFatBridge(image, driver)
        try:
            handle, lock = b.open_file("/A.BIN", os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
            first = b.write_handle(handle, data[: size * (FREE + 1)])
            assert first == size * FREE and b.last_reply[3] == 221, (first, b.last_reply)
            okay(b.delete_object(0, "FILLER.BIN"))
            rest = data[first:]
            assert b.write_handle(handle, rest) == len(rest)
            b.close_file(handle)
            if lock:
                b.free_lock(lock)
            b.flush_volume()
        finally:
            b.shutdown_handler()
            b.close()
        verify_image(image, {"A.BIN": data})


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    args = ap.parse_args()
    with dirty_memory():
        for profile in ("fat12_1440", "fat16_32m", "fat32_128m"):
            case(args.driver, profile)
            print(f"short write {profile}: ok")


if __name__ == "__main__":
    main()
