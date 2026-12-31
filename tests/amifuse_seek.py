#!/usr/bin/env python3
"""Seeks in fragmented files of thousands of clusters: every read after a random seek is checked against a model, while the files grow, shrink and get replaced through other handles, on FAT12, FAT16, FAT32 and exFAT. fsck.fat or fsck.exfat checks the volume afterwards.

Status: handler-in-the-loop tier. Needs amifuse, dosfstools, exfatprogs and the built handler (make fat95-020).
Run: python3 tests/amifuse_seek.py [--driver FILE] [--seeds N] [--first N] [--steps N]"""

import argparse
from pathlib import Path
import itertools
import random
import shutil
import struct
import tempfile
import amifuse_media as media
from amifuse_bridge import RawFatBridge, dirty_memory
from amifuse_dosrules import END, NEW_FILE, OLD_FILE, READ_WRITE, Packets
from amifuse_exfat import bridge
from amifuse_images import create_image, inspect_image, verify_image
import exfat_image as ex
from toolchain import ROOT

SET_COMMENT = 28
SIZES = {"fat12_1440": 500_000, "fat16_32m": 3_000_000, "fat32_128m": 1_500_000, "exfat": 3_000_000}


def volume(d, driver, profile):
    """The handler on a new volume with small clusters, and its image."""
    image = Path(d) / "seek.img"
    if profile == "exfat":
        ex.mkfs(image, 64 << 20, "SEEK", cluster_kib=1).close()
        return bridge(image, driver), image
    create_image(image, profile)
    return RawFatBridge(image, driver), image


def check(image, profile):
    if profile == "exfat":
        ok, report = ex.fsck(image)
        assert ok, report
    else:
        verify_image(image)


def data_start(image, profile):
    """Where the clusters begin, in bytes."""
    if profile == "exfat":
        with Path(image).open("rb") as f:
            return struct.unpack_from("<I", f.read(512), 88)[0] * 512
    v = inspect_image(image)
    return (v.reserved_sectors + v.fat_count * v.sectors_per_fat) * 512


def clear_dirty(image, profile):
    """Read errors and repairs leave a volume dirty on purpose; fsck shall look for the rest."""
    if not profile.startswith(("fat16", "fat32")):
        return
    v = inspect_image(image)
    at, bit = (3, 0x80) if v.fat_bits == 16 else (7, 0x08)
    with Path(image).open("r+b") as f:
        for copy in range(v.fat_count):
            f.seek((v.reserved_sectors + copy * v.sectors_per_fat) * 512 + at)
            byte = f.read(1)[0]
            f.seek(-1, 1)
            f.write(bytes([byte | bit]))


def other_clusters(driver, profile):
    """A file sought in from end to end is cut, or cut to nothing, and grows again after another file took its clusters: seeks go to the new clusters."""
    size = SIZES[profile]
    with tempfile.TemporaryDirectory() as d:
        b, image = volume(d, driver, profile)
        p = Packets(b)
        try:
            for keep in (size // 2, 0):
                model = bytearray(random.Random(keep).randbytes(size))
                with p.handles("file", NEW_FILE) as (fh,), p.handles("other", NEW_FILE) as (other,):
                    for i in range(0, size, 50_000):  # in turns, so neither is contiguous
                        assert p.write(fh, bytes(model[i : i + 50_000]))
                        assert p.write(other, b"o" * 3000) == 3000
                    p.seek(fh, 0)
                    p.seek(fh, size - 1)
                    p.seek(fh, 0)
                    assert p.resize(fh, keep) == keep
                    for i in range(4):  # FAT gives an old file clusters behind its last one
                        p.put(f"new{keep}.{i}", b"x" * (size // 40))
                    assert p.write(other, b"x" * (size // 40)) == size // 40
                    p.seek(fh, keep)
                    assert p.write(fh, bytes(model[keep:])) == size - keep
                    for at in range(size - 1000, 0, -size // 80):
                        p.seek(fh, at)
                        got = b.read_handle(fh, 1000)
                        assert got == model[at : at + 1000], (profile, keep, at)
            b.shutdown_handler()
        finally:
            b.close()
        check(image, profile)


def fragmented(p, name, data):
    """Write data to a file in turns with another one."""
    step = len(data) // 60
    with p.handles(name, NEW_FILE) as (fh,), p.handles("between", NEW_FILE) as (other,):
        for i in range(0, len(data), step):
            assert p.write(fh, data[i : i + step])
            assert p.write(other, b"o" * 3000) == 3000


def compare(p, name, model, what):
    """Read all over the file, from the end to the start, through a new handle."""
    with p.handles(name, OLD_FILE) as (fh,):
        for at in range(len(model) - 500, 0, -max(1, len(model) // 60)):
            p.seek(fh, at)
            assert p.b.read_handle(fh, 500) == model[at : at + 500], (what, at)


def read_fault(driver, profile):
    """A read that failed leaves the handle where it was: later seeks, reads and writes through it and through new handles use the right clusters."""
    size = SIZES[profile]
    for at, length in ((0, 32768), (0, 3000), (size // 3, 20000)):
        with tempfile.TemporaryDirectory() as d:
            b, image = volume(d, driver, profile)
            p, model = Packets(b), bytearray(random.Random(at).randbytes(size))
            try:
                fragmented(p, "file", bytes(model))
                b.shutdown_handler()
            finally:
                b.close()
            data = data_start(image, profile)  # an error in the FAT would protect the volume
            b = bridge(image, driver) if profile == "exfat" else RawFatBridge(image, driver)
            p = Packets(b)
            try:
                with p.handles("file", READ_WRITE) as (fh,):
                    p.seek(fh, at)
                    b.backend._fat95_read_fault = lambda io, data=data: io.offset.val >= data
                    assert not b.read_handle(fh, length)
                    b.backend._fat95_read_fault = None
                    assert b.read_handle(fh, length) == model[at : at + length], (profile, at)
                    p.seek(fh, at)
                    b.backend._fat95_read_fault = lambda io, data=data: io.offset.val >= data
                    b.read_handle(fh, length)
                    b.backend._fat95_read_fault = None
                    p.seek(fh, size * 3 // 4)
                    assert b.read_handle(fh, 500) == model[size * 3 // 4 :][:500], (profile, at)
                compare(p, "file", model, (profile, at))
                with p.handles("file", READ_WRITE) as (fh,):
                    p.seek(fh, size // 2)
                    assert p.write(fh, b"w" * 1000) == 1000
                    model[size // 2 : size // 2 + 1000] = b"w" * 1000
                assert p.content("file") == model, (profile, at)
                b.shutdown_handler()
            finally:
                b.close()
            clear_dirty(image, profile)
            check(image, profile)


def end_of_file(driver, profile):
    """A handle at the end of a file finds its way after another handle made the file longer, also when the end is where a mark goes."""
    with tempfile.TemporaryDirectory() as d:
        b, image = volume(d, driver, profile)
        p = Packets(b)
        cluster = 1024 if profile == "exfat" else inspect_image(image).cluster_size
        try:
            for clusters in (64, 128):
                model = bytearray(random.Random(clusters).randbytes(clusters * cluster))
                fragmented(p, "file", bytes(model))
                with p.handles("file", READ_WRITE, READ_WRITE) as (one, two):
                    p.seek(one, 0, END)
                    p.seek(two, 0, END)
                    more = random.Random(1).randbytes(100 * cluster)
                    assert p.write(two, more) == len(more)
                    model += more
                    at = len(model) - 700
                    p.seek(one, at)
                    assert b.read_handle(one, 700) == model[at:], (profile, clusters)
                compare(p, "file", model, (profile, clusters))
            b.shutdown_handler()
        finally:
            b.close()
        check(image, profile)


# - - volumes made by hand - - - - - - - - - - - - - - - - - - - - - -


def by_hand(image, files, profile="fat16_32m"):
    """A FAT16 or FAT32 volume with files: name -> (clusters, size in clusters); each cluster holds its number."""
    create_image(image, profile)
    v = inspect_image(image)
    width, end = (2, 0xFFFF) if v.fat_bits == 16 else (4, 0x0FFFFFFF)
    entries, fat = b"", {}
    for name, (chain, size) in files.items():
        for a, b in zip(chain, [*chain[1:], end], strict=True):
            fat.setdefault(a, b)
        entries += struct.pack(
            "<11sB8xH4xHI",
            name.ljust(11).encode(),
            0x20,
            chain[0] >> 16,
            chain[0] & 0xFFFF,
            size * v.cluster_size,
        )
    with Path(image).open("r+b") as f:
        for copy in range(v.fat_count):
            for a, b in fat.items():
                f.seek((v.reserved_sectors + copy * v.sectors_per_fat) * 512 + width * a)
                f.write(b.to_bytes(width, "little"))
        f.seek(17)
        roots = struct.unpack("<H", f.read(2))[0]  # none on FAT32, where the root is cluster 2
        root = data_start(image, profile)
        f.seek(root + 32)  # the volume label comes first
        f.write(entries)
        for a in fat:
            f.seek(root + roots * 32 + (a - 2) * v.cluster_size)
            f.write(struct.pack(">I", a) * (v.cluster_size // 4))
    return v.cluster_size


def words(clusters, cluster):
    return bytearray(b"".join(struct.pack(">I", c) * (cluster // 4) for c in clusters))


def scandisk(driver):
    """!scandisk cuts a file that runs into another one; the file grows again and seeks stay out of the other one."""
    one, two = [*range(2, 402)], [*range(500, 600)]
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "cross.img"
        cluster = by_hand(image, {"AAA": (one, 400), "BBB": (two + one[200:], 300)})
        b = RawFatBridge(image, driver)
        p = Packets(b)
        try:
            with p.handles("BBB", OLD_FILE) as (fh,):
                p.seek(fh, 0, END)
            assert p.result(SET_COMMENT, 0, 0, "AAA", "!scandisk") == "ok"
            model = words(two, cluster)
            assert p.content("BBB") == model
            more = random.Random(2).randbytes(200 * cluster)
            with p.handles("BBB", READ_WRITE) as (fh,):
                p.seek(fh, 0, END)
                assert p.write(fh, more) == len(more)
                model += more
                p.seek(fh, 130 * cluster)
                assert p.write(fh, b"w" * 100) == 100
                model[130 * cluster : 130 * cluster + 100] = b"w" * 100
            compare(p, "BBB", model, "scandisk")
            assert p.content("AAA") == words(one, cluster)
            b.shutdown_handler()
        finally:
            b.close()
        clear_dirty(image, "fat16_32m")
        verify_image(image)


def chain_too_long(driver):
    """A file with more clusters than its size needs is cut by some bytes at its end and written on."""
    with tempfile.TemporaryDirectory() as d:
        fat, exfat = Path(d) / "long.img", Path(d) / "exlong.img"
        chain = [*range(2, 402)]
        cluster = by_hand(fat, {"LONG": (chain, 60)})
        whole = bytes(words(chain[:60], cluster))
        with ex.mkfs(exfat, 64 << 20, "LONG", cluster_kib=1) as x:
            allocate, spare = x.allocate, 340
            x.allocate = lambda count, **how: allocate(count + spare, **how)
            x.add_file("LONG", whole, contiguous=False)
        for image, start in ((fat, RawFatBridge), (exfat, bridge)):
            b = start(image, driver)
            p = Packets(b)
            try:
                model = whole[:-10]
                more = random.Random(3).randbytes(100 * cluster)
                with p.handles("LONG", READ_WRITE) as (fh,):
                    p.seek(fh, 0, END)
                    assert p.resize(fh, len(model)) == len(model)
                    assert p.write(fh, more) == len(more)
                assert p.content("LONG") == model + more, image.name
                b.shutdown_handler()
            finally:
                b.close()


def chain_too_short(driver):
    """A seek behind the end of a chain that is too short for the file fails and leaves the position."""
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "short.img"
        chain = [*range(2, 194)]  # ends where a mark goes
        cluster = by_hand(image, {"SHORT": (chain, 400)})
        b = RawFatBridge(image, driver)
        p = Packets(b)
        try:
            for at, far in itertools.product((0, 150), (193, 256, 300)):
                with p.handles("SHORT", OLD_FILE) as (fh,):
                    p.seek(fh, at * cluster)
                    assert p.seek(fh, far * cluster)[1] == 219, (at, far)  # seek error
                    assert b.read_handle(fh, 500) == words([chain[at]], cluster)[:500], (at, far)
        finally:
            b.close()


def same_low_word(driver):
    """Two files whose first clusters differ by 65536 are told apart."""
    one, two = [*range(5, 305)], [65541, *range(70000, 70299)]
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "word.img"
        cluster = by_hand(image, {"ONE": (one, 300), "TWO": (two, 300)}, "fat32_128m")
        b = RawFatBridge(image, driver)
        p = Packets(b)
        try:
            with p.handles("ONE", OLD_FILE) as (fh,):
                p.seek(fh, 299 * cluster)
                p.seek(fh, 0)
            compare(p, "TWO", words(two, cluster), "low word")
        finally:
            b.close()


def card_swap(driver):
    """After a card swap seeks follow the chain of the new card, though both files start at the same cluster."""
    chains = ([2, *range(10, 409)], [2, *range(1000, 1399)])
    with tempfile.TemporaryDirectory() as d:
        images = [Path(d) / "first.img", Path(d) / "second.img"]
        for image, chain in zip(images, chains, strict=True):
            cluster = by_hand(image, {"FILE": (chain, 400)})
        control = media.MediaControl()
        media._active = control
        b = None
        try:
            b = media.MediaBridge(images[0], driver)
            p = Packets(b)
            for turn, chain in enumerate(chains):
                if turn:
                    control.present = False
                    control.generation += 1
                    control.deliver_interrupt(b)
                    p.result(8, 0, "FILE", 0xFFFFFFFE)  # the handler sees the empty slot
                    control.insert(b, images[1])
                    b.finish_background()
                with p.handles("FILE", OLD_FILE) as (fh,):
                    p.seek(fh, 0, END)
                    p.seek(fh, 0)
                compare(p, "FILE", words(chain, cluster), turn)
        finally:
            media._active = None
            if b:
                b.close()


def nearly_4_gbytes(driver):
    """The first cluster of a file of up to 4 GBytes less one byte can be read."""
    with tempfile.TemporaryDirectory() as d:
        image, copy = Path(d) / "big.img", Path(d) / "copy.img"
        create_image(image, "fat32_128m")
        b = RawFatBridge(image, driver)
        try:
            Packets(b).put("BIG.BIN", b"start of the file" * 100)
            b.shutdown_handler()
        finally:
            b.close()
        for size in (2**32 - 1, 2**32 - 511, 2**32 - 512):
            shutil.copy(image, copy)
            with copy.open("r+b") as f:
                f.seek(f.read(8 << 20).index(b"BIG     BIN") + 28)
                f.write(struct.pack("<I", size))
            b = RawFatBridge(copy, driver)
            try:
                with Packets(b).handles("BIG.BIN", OLD_FILE) as (fh,):
                    assert b.read_handle(fh, 64) == (b"start of the file" * 100)[:64], size
            finally:
                b.close()


BY_HAND = (
    scandisk,
    chain_too_long,
    chain_too_short,
    same_low_word,
    card_swap,
    nearly_4_gbytes,
)


def seeks(driver, profile, seed, steps):
    """Two fragmented files, two handles each; reads, writes, resizes and replacements in random order."""
    rng = random.Random(seed)
    with tempfile.TemporaryDirectory() as d:
        b, image = volume(d, driver, profile)
        p, size = Packets(b), SIZES[profile]
        names = ("one", "two")
        data = {n: bytearray() for n in names}
        try:
            with p.handles("one", NEW_FILE) as (one,), p.handles("two", NEW_FILE) as (two,):
                while len(data["one"]) < size:  # in turns, so neither is contiguous
                    for name, fh in (("one", one), ("two", two)):
                        part = rng.randbytes(rng.randrange(size // 200, size // 60))
                        assert p.write(fh, part) == len(part)
                        data[name] += part
            opened = {n: [p.open(n, READ_WRITE)[0] for _ in range(2)] for n in names}
            pos = {fh: 0 for n in names for fh in opened[n]}
            for step in range(steps):
                name = rng.choice(names)
                fh, model = rng.choice(opened[name]), data[name]
                what = (seed, step, name)
                action = rng.random()
                if action < 0.85:
                    if rng.random() < 0.5:  # near where the handle is, mostly back
                        at = pos[fh] + rng.randrange(-40_000, 10_000)
                    else:
                        at = rng.randrange(len(model) + 1)
                    at = max(0, min(at, len(model)))
                    old, _ = p.seek(fh, at)
                    assert old == pos[fh], (what, old, pos[fh])
                    pos[fh] = at
                    want = rng.randrange(1, 3000)
                    if rng.random() < 0.8:
                        assert b.read_handle(fh, want) == model[at : at + want], (what, at, want)
                        pos[fh] = min(at + want, len(model))
                    else:
                        part = rng.randbytes(want)
                        assert p.write(fh, part) == want, what
                        model[at : at + want] = part
                        pos[fh] = at + want
                elif action < 0.98:
                    new = max(0, len(model) + rng.randrange(-size // 4, size // 8))
                    new = max([new, *(pos[h] for h in opened[name])])  # not below a handle
                    if new > len(model):
                        for h in opened[name]:
                            p.seek(h, 0)
                            pos[h] = 0
                        p.seek(fh, len(model))
                        part = rng.randbytes(new - len(model))
                        assert p.write(fh, part) == len(part), what
                        model += part
                        pos[fh] = new
                    else:
                        assert p.resize(fh, new) == new, what
                        del model[new:]
                else:  # a new file, likely from the clusters of the old one
                    for h in opened[name]:
                        b.close_file(h)
                        del pos[h]
                    data[name] = model = bytearray(rng.randbytes(rng.randrange(size)))
                    p.put(name, bytes(model))
                    opened[name] = [p.open(name, READ_WRITE)[0] for _ in range(2)]
                    pos |= dict.fromkeys(opened[name], 0)
            for fh in pos:
                b.close_file(fh)
            for name in names:
                assert p.content(name) == data[name], (seed, name)
            b.shutdown_handler()
        finally:
            b.close()
        check(image, profile)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    ap.add_argument("--profile", choices=SIZES, action="append")
    ap.add_argument("--seeds", type=int, default=2, help="random runs per file system")
    ap.add_argument("--first", type=int, default=0, help="the first seed")
    ap.add_argument("--steps", type=int, default=300)
    args = ap.parse_args()
    with dirty_memory():
        for profile in args.profile or SIZES:
            for case in (other_clusters, read_fault, end_of_file):
                case(args.driver, profile)
            if profile == "fat16_32m":
                for case in BY_HAND:
                    case(args.driver)
            for seed in range(args.first, args.first + args.seeds):
                seeks(args.driver, profile, seed, args.steps)
            print(f"seek {profile}: ok")


if __name__ == "__main__":
    main()
