#!/usr/bin/env python3
"""FormatDisk's layout and zero writes: the FAT32 cluster table and the large requests.

Status: unit tier, collected by make test on 68000 and 68020.
Run: make test
"""

import tempfile
import unittest
from pathlib import Path

from harness import C, GLOBALS, Handler, load

GB = 1024 * 1024 * 1024 // 512  # 512-byte blocks per GiB
FRAME = 0x58000  # a5 of the FormatDisk frame fmd_zero reads
ZERO = 0x7A000  # the cleared zero buffer: 64 KiB at most, the stack is at 0x90000
FORMAT_BUF = 0x5C000  # FormatDisk's own buffer: MSDE_Sizeof bytes, then a block


class ClusterTable(unittest.TestCase):
    """AutoLayout picks the FAT32 cluster size Windows and macOS pick for the volume size."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.image = load(Path(cls.temp.name) / "fat95.hunk")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def layout(self, blocks):
        """Run AutoLayout on an empty FAT32 volume of `blocks` blocks; return (cluster bytes, FAT blocks, data start)."""
        h = Handler(self.image)  # only one machine may be live: close it here
        try:
            h.set("TotalBlocks", blocks)
            h.set("FATType", 0xFFFF, 2)
            h.run("AutoLayout")
            return (
                h.get("BlocksPerCluster", 1) * 512,
                h.get("BlocksPerFAT"),
                h.get("RootStartBlock"),
            )
        finally:
            h.close()

    def test_fat32_cluster_sizes(self):
        """4 KiB up to 8 GiB, 8 KiB up to 16, 16 KiB up to 32 and 32 KiB above, at both sides of each step."""
        for gib, size in (
            (2, 4096),
            (8, 4096),
            (9, 8192),
            (16, 8192),
            (17, 16384),
            (32, 16384),
            (33, 32768),
            (60, 32768),
            (500, 32768),
            (2047, 32768),
        ):
            with self.subTest(gib=gib):
                self.assertEqual(self.layout(gib * GB)[0], size)

    def test_fat_covers_every_cluster(self):
        """The FAT holds an entry for every data cluster plus the two reserved ones, and FAT32 needs 65525 clusters."""
        for gib in (8, 9, 33, 60, 2047):
            with self.subTest(gib=gib):
                cluster, fat, data = self.layout(gib * GB)
                clusters = (gib * GB - data) * 512 // cluster
                self.assertGreaterEqual(fat * 512 // 4, clusters + 2)
                self.assertGreaterEqual(clusters, 65525)


class ZeroWrites(unittest.TestCase):
    """fmd_zero writes a run of zero blocks with few large requests, or block by block without a buffer."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.image = load(Path(cls.temp.name) / "fat95.hunk")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def zero(self, first, count, buffer_blocks, maxtransfer=65536):
        """Run fmd_zero; return the write events, the blocks written and d2 afterwards."""
        h = Handler(self.image)
        self.addCleanup(h.close)
        h.mem.w32(GLOBALS + C["EnvecBuf"] + C["DE_MaxTransfer"], maxtransfer)
        h.mem.w32(FRAME - 16, ZERO if buffer_blocks else 0)
        h.mem.w32(FRAME - 20, buffer_blocks)
        h.mem.w_block(ZERO, bytes(512 * max(buffer_blocks, 1)))
        h.mem.w_block(FORMAT_BUF, bytes(32 + 512))
        for lba in range(2048 + first, 2048 + first + count):
            h.disk[lba] = bytearray(b"\xaa" * 512)
        h.run("fmd_zero", regs={2: first, 3: count, 10: FORMAT_BUF, 13: FRAME})
        writes = [e for e in h.events if e[0] == "write"]
        return writes, h, h.cpu.r_reg(2)

    def test_large_requests(self):
        """A FAT's zero blocks go out MaxTransfer at a time from the zero buffer, and every one ends zero."""
        writes, h, after = self.zero(1, 1000, 128, maxtransfer=16384)
        self.assertEqual(after, 1001)
        self.assertEqual(len(writes), -(-1000 // 32))  # 16 KiB MaxTransfer = 32 blocks
        for lba in range(2049, 3049):
            self.assertEqual(bytes(h.disk[lba]), bytes(512), lba)
        self.assertNotIn(2048, [lba for _, lba in writes])
        self.assertNotIn(3049, h.disk)

    def test_buffer_smaller_than_maxtransfer(self):
        """With a buffer smaller than MaxTransfer each request takes the whole buffer."""
        writes, h, after = self.zero(1, 1000, 100, maxtransfer=131072)
        self.assertEqual(after, 1001)
        self.assertEqual([lba for _, lba in writes], list(range(2049, 3049, 100)))
        for lba in range(2049, 3049):
            self.assertEqual(bytes(h.disk[lba]), bytes(512), lba)

    def test_without_buffer(self):
        """Without memory for the zero buffer each block is its own request, as before."""
        writes, h, after = self.zero(5, 40, 0)
        self.assertEqual(after, 45)
        self.assertEqual([lba for _, lba in writes], list(range(2053, 2093)))
        for lba in range(2053, 2093):
            self.assertEqual(bytes(h.disk[lba]), bytes(512), lba)

    def test_nothing_to_do(self):
        """A count of 0 writes nothing."""
        writes, _, after = self.zero(7, 0, 128)
        self.assertEqual((writes, after), ([], 7))

    def test_exfat_without_buffer(self):
        """fx_zero without a zero buffer clears the block in a2 first, so each block it writes is zero."""
        h = Handler(self.image)
        self.addCleanup(h.close)
        h.mem.w32(FRAME - 16, 0)
        h.mem.w32(FRAME - 20, 0)
        h.mem.w_block(FORMAT_BUF, b"\x55" * (32 + 512))
        for lba in range(2048 + 3, 2048 + 13):
            h.disk[lba] = bytearray(b"\xaa" * 512)
        h.run("fx_zero", regs={0: 3, 1: 10, 2: 77, 3: 88, 10: FORMAT_BUF, 13: FRAME})
        writes = [lba for e, lba in h.events if e == "write"]
        self.assertEqual(writes, list(range(2051, 2061)))
        for lba in range(2051, 2061):
            self.assertEqual(bytes(h.disk[lba]), bytes(512), lba)
        self.assertEqual((h.cpu.r_reg(2), h.cpu.r_reg(3)), (77, 88))


class ZeroBuffer(unittest.TestCase):
    """fmd_zalloc takes 128 KiB for the zero buffer at most, and no more than the longest zero run its caller names."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.image = load(Path(cls.temp.name) / "fat95.hunk")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def sizes(self, limit, memory=True):
        """Run fmd_zalloc for runs of at most `limit` blocks, then fmd_zfree; return (bytes allocated, blocks noted, bytes freed)."""
        h = Handler(self.image)
        self.addCleanup(h.close)
        h.set("ExecBase", 0x70000)
        calls = []

        def alloc():
            calls.append(h.cpu.r_reg(0))
            h.result(ZERO if memory else 0)

        def free():
            calls.append(h.cpu.r_reg(0))
            h.result(0)

        h.trap(0x70000 + C["AllocMem"], alloc)
        h.trap(0x70000 + C["FreeMem"], free)
        h.run("fmd_zalloc", regs={0: limit, 13: FRAME})
        blocks = h.mem.r32(FRAME - 20)
        h.run("fmd_zfree", regs={13: FRAME})
        return calls[0], blocks, calls[1] if len(calls) > 1 else None

    def test_floppy_takes_what_it_needs(self):
        """A 720K floppy, data from block 14 on, gets a 7 KiB buffer and frees as much."""
        self.assertEqual(self.sizes(14), (14 * 512, 14, 14 * 512))

    def test_large_volume_takes_128k(self):
        """A FAT32 volume with the data far out gets the full 128 KiB."""
        self.assertEqual(self.sizes(32768), (131072, 256, 131072))

    def test_no_limit_takes_128k(self):
        """FormatExFat names no limit (-1) and gets the full 128 KiB."""
        self.assertEqual(self.sizes(0xFFFFFFFF), (131072, 256, 131072))

    def test_without_memory(self):
        """Without memory the block count stays 0 and nothing is freed."""
        self.assertEqual(self.sizes(32768, memory=False), (131072, 0, None))


if __name__ == "__main__":
    unittest.main()
