"""exFAT up-case table: units beyond the kept range come from the disk.

Run: make test"""

import struct
import tempfile
import unittest
from pathlib import Path

from harness import Handler, load


class ExFatUpcase(unittest.TestCase):
    """ExUpperDisk reads the volume's up-case table for the units the RAM table does not keep."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.image = load(Path(cls.temp.name) / "handler.hunk")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        self.h = Handler(self.image)
        self.addCleanup(self.h.close)

    def test_upper_case_beyond_the_kept_range_comes_from_the_disk(self):
        """ExUpperUnit maps units from 512 through the table on the disk, plain entries and FFFF skip runs, and keeps every other register."""
        h = self.h
        h.exec_memory()
        words = [ord(chr(u).upper()) if len(chr(u).upper()) == 1 else u for u in range(0x600)]
        words += [0xFFFF, 0xF000] + list(range(0xF600, 0x10000))
        data = b"".join(struct.pack("<H", w) for w in words)
        for i in range(0, len(data), 512):
            h.disk[h.get("FirstBlock") + 1 + i // 512] = bytearray(
                data[i : i + 512].ljust(512, b"\0")
            )
        h.set("ExUpcaseClu", 3)
        h.set("ExUpcaseLen", len(data))
        h.set("ClusterShift", 0, 2)
        h.set("RootDirEnd", 0)
        for unit, want in (
            (0x3B1, 0x391),
            (0x430, 0x410),
            (0x416, 0x416),
            (0x600, 0x600),
            (0x1234, 0x1234),
            (0xD83D, 0xD83D),
            (0xF5FF, 0xF5FF),
            (0xF600, 0xF600),
            (0xFFF0, 0xFFF0),
        ):
            kept = {1: 0x13570001, 8: 0x13570008, 9: 0x13570009, 14: 0x1357000E}
            self.assertEqual(h.run("ExUpperDisk", d0=unit, regs=kept), want, hex(unit))
            for reg in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 14):
                self.assertEqual(h.cpu.r_reg(reg), 0x13570000 + reg, (hex(unit), reg))


if __name__ == "__main__":
    unittest.main()
