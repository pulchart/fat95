"""The name search leaves out other long names before it converts them."""

import random
import tempfile
import unittest
from pathlib import Path

from harness import Handler, load

NAME, ENTRY, TABLES = 0x52000, 0x53000, 0x54000
OFFSETS = [*range(1, 11, 2), *range(14, 26, 2), 28, 30]


def portions(name):
    """The 13-unit portions of a long name on disk, terminated and padded."""
    units = [ord(c) for c in name]
    if len(units) % 13:
        units.append(0)
    units += [0xFFFF] * (-len(units) % 13)
    return [units[i : i + 13] for i in range(0, len(units), 13)]


class NameFilter(unittest.TestCase):
    """LfnDiffers rejects every name but the wanted one in any case."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def setUp(self):
        self.h = Handler(self.image)
        self.addCleanup(self.h.close)
        self.h.set("EscChar", ord("%"), 1)

    def differs(self, wanted, disk):
        """Whether any entry of the disk name is rejected for the wanted one."""
        h = self.h
        h.mem.w_block(NAME, wanted.encode("latin-1") + b"\0")
        h.set("WantedName", NAME)
        h.set("WantedStart", 0)
        rejected = False
        parts = portions(disk)
        for index, units in enumerate(parts):
            entry = bytearray(32)
            entry[0] = index + 1 | (0x40 if index + 1 == len(parts) else 0)
            for offset, unit in zip(OFFSETS, units, strict=True):
                entry[offset : offset + 2] = unit.to_bytes(2, "little")
            h.mem.w_block(ENTRY, bytes(entry))
            kept = {reg: 0x13570000 + reg for reg in (1, 2, 3, 8, 9, 14)}
            zero = h.run("LfnDiffers", d0=index * 26, a2=ENTRY, regs=kept) == index * 26
            self.assertTrue(zero, "d0 is kept")
            for reg, value in kept.items():
                self.assertEqual(h.cpu.r_reg(reg), value, reg)
            rejected |= bool(h.cpu.r_sr() & 4)
        return rejected

    def test_the_wanted_name_passes_in_any_case(self):
        """Every length up to the limit passes, in either case, also with characters from $80 and a %."""
        for length in range(1, 104):
            name = "".join(random.Random(length).choices("aZ09 ._-{@", k=length))
            self.assertFalse(self.differs(name, name.swapcase()), name)
        for name in ("100%", "%%", "\xe4\xf6\xfc.txt", "a%b" * 9):
            disk = name.replace("%%", "%")
            self.assertFalse(self.differs(name, disk), name)
        self.assertFalse(self.differs("%880.txt", "\u0100.txt"), "an escape")
        self.assertFalse(self.differs("\xe4.txt", "\xc4.TXT"))

    def test_other_names_are_left_out(self):
        """A name of another length or with another ASCII character is rejected, wherever it differs."""
        for length in range(1, 60):
            name = "n" * length
            self.assertTrue(self.differs(name, name + "x"), length)
            self.assertTrue(self.differs(name + "x", name), length)
            at = length // 2
            self.assertTrue(self.differs(name, name[:at] + "7" + name[at + 1 :]), length)

    def test_characters_beyond_ascii(self):
        """Characters from $80 fold as in the full comparison and differ from ASCII ones."""
        self.assertTrue(self.differs("a\xe4b", "axb"))
        self.assertTrue(self.differs("axb", "a\u0416b"))
        self.assertTrue(self.differs("\xe4", "\xf6"))
        self.assertFalse(self.differs("%90M", "\u0436"), "an escape in the other case")
        self.assertFalse(self.differs("I", "\u0131"), "the dotless i folds to I")

    def test_a_code_page_gives_the_units(self):
        """With a code page loaded a typed byte stands for its character there, in either case."""
        table = [
            ord(bytes([b]).decode("cp1250", "replace")) if b != 0x5F else 0x5F for b in range(256)
        ]
        self.h.mem.w_block(TABLES, b"".join(unit.to_bytes(2, "big") for unit in table))
        self.h.set("CodePage", TABLES)
        self.assertFalse(self.differs("\x9akoda.txt", "\u0160KODA.TXT"))
        self.assertFalse(self.differs("\x8akoda.txt", "\u0161koda.txt"))
        self.assertTrue(self.differs("\x9akoda.txt", "\x9akoda.txt"))
        self.assertTrue(self.differs("\x9akoda.txt", "\u010dkoda.txt"))

    def test_letters_and_their_neighbours(self):
        """Only letters fold: @ and `, [ and { stay different."""
        for a, b in ("@`", "[{", "^~", "_\x7f"):
            self.assertTrue(self.differs(a, b), a + b)


if __name__ == "__main__":
    unittest.main()
