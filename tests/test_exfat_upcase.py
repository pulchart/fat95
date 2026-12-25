"""exFAT up-case table: loaded into memory at mount, names hash and compare through it.

Run: make test"""

import random
import struct
import tempfile
import unittest
from pathlib import Path

from harness import C, Handler, load

NAMES = 0x40000


def escaped(text):
    """Amiga text of a name: Latin-1 bytes, ^ escapes (the default) for the other units."""
    digits = "0123456789ABCDEFGHIJKLMNOPQRSTUV"
    out = ""
    for char in text:
        cp = ord(char)
        if cp < 0x100:
            out += char
        elif cp < 0x800:
            out += "^" + digits[8 | cp >> 10] + digits[cp >> 5 & 31] + digits[cp & 31]
        else:
            out += (
                "^"
                + digits[12 | cp >> 14]
                + digits[cp >> 9 & 31]
                + digits[cp >> 4 & 31]
                + digits[cp << 1 & 31]
            )
    return out.encode("latin-1")


def python_upper():
    """A full up-case table: Python's one-unit upper case of every BMP unit."""
    table = []
    for unit in range(0x10000):
        upper = chr(unit).upper()
        table.append(ord(upper) if len(upper) == 1 and ord(upper) < 0x10000 else unit)
    return table


def mixed_upper(seed):
    """The mandatory ASCII mapping, then runs of every unit and of every second unit, single units, shared and differing deltas from 512 on."""
    rng = random.Random(seed)
    table = list(range(0x10000))
    for unit in range(ord("a"), ord("z") + 1):
        table[unit] = unit - 32
    unit = 0x200
    while unit < 0xC00:
        kind = rng.randrange(5)
        delta = rng.choice((1, -1, 2, -32, 0x40, rng.randrange(1, 0x10000)))
        step = 2 if kind < 2 else 1
        for _ in range(rng.randrange(1, 12) if kind < 4 else 1):
            table[unit] = (unit + delta) & 0xFFFF
            unit += step
        unit += rng.choice((0, 1, 2, 3, 40))
    for unit in rng.sample(range(0xC00, 0x10000), 200):
        table[unit] = rng.randrange(0x10000)
    return table


def compress(table):
    """The on-disk form: identity runs of three units and more become FFFF and a count."""
    words, unit = [], 0
    while unit < len(table):
        end = unit
        while end < len(table) and table[end] == end:
            end += 1
        if end - unit >= 3:
            words += [0xFFFF, end - unit]
            unit = end
        else:
            words.append(table[unit])
            unit += 1
    return words


def table_checksum(data):
    """TableChecksum of the up-case table bytes."""
    total = 0
    for byte in data:
        total = ((total >> 1) | (total & 1) << 31) + byte & 0xFFFFFFFF
    return total


def encode(words):
    """Little-endian bytes of table words."""
    return b"".join(struct.pack("<H", w) for w in words)


class ExFatUpcase(unittest.TestCase):
    """ExLoadUpper keeps the volume's whole up-case table in memory; ExUpperUnit and the exFAT name compare fold through it."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.image = load(Path(cls.temp.name) / "handler.hunk")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        self.h = Handler(self.image)
        self.addCleanup(lambda: self.h.close())
        self.freed = []

    def mount(self, table, fail_alloc=False, data=None, length=None, checksum=None):
        """Put table (or the raw data) on the disk as the up-case table of an exFAT volume and run ExLoadUpper; length and checksum default to the data's."""
        h = self.h
        h.exec_memory()
        if fail_alloc:
            h.trap(0x70000 + C["AllocMem"], lambda: h.result(0))
        h.trap(0x70000 + C["FreeMem"], lambda: self.freed.append((h.cpu.r_reg(9), h.cpu.r_reg(0))))
        h.set("SingleBuf", 0x30000)
        h.mem.w32(0x30000 + C["BB_BlockNum"], 0xFFFFFFFF)
        if data is None:
            data = encode(compress(table))
        length = len(data) if length is None else length
        for i in range(0, len(data), 512):
            h.disk[h.get("FirstBlock") + 1 + i // 512] = bytearray(
                data[i : i + 512].ljust(512, b"\0")
            )
        h.set("FATType", 0xFFFE, 2)
        h.set("ExUpcaseClu", 3)
        h.set("ExUpcaseLen", length)
        h.set_if("ExUpcaseSum", table_checksum(data[:length]) if checksum is None else checksum)
        h.set("ClusterShift", 0, 2)
        h.set("RootDirEnd", 0)
        h.run("ExLoadUpper")

    def check_units(self, table, units):
        """ExUpperUnit maps each unit as table says, keeps every other register and reads nothing from the disk."""
        h = self.h
        h.events.clear()
        kept = {1: 0x13570001, 8: 0x13570008, 9: 0x13570009, 14: 0x1357000E}
        for unit in units:
            self.assertEqual(h.run("ExUpperUnit", d0=unit, regs=kept), table[unit], hex(unit))
            for reg in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 14):
                self.assertEqual(h.cpu.r_reg(reg), 0x13570000 + reg, (hex(unit), reg))
        self.assertEqual(h.events, [], "no disk reads after the mount")

    def test_every_unit_folds_through_the_table_in_memory(self):
        """After ExLoadUpper every unit maps as the table says, from 512 too, without reading the disk; registers are kept."""
        table = python_upper()
        self.mount(table)
        self.check_units(table, range(0x10000))

    def test_runs_and_skipped_units_map_as_the_table_says(self):
        """Runs of every unit and of every second unit, single units and the units a run skips map exactly as the table says."""
        for seed in (1, 2, 3):
            with self.subTest(seed=seed):
                self.h.close()
                self.h = Handler(self.image)
                table = mixed_upper(seed)
                self.mount(table)
                self.check_units(
                    table,
                    list(range(0x1F0, 0xC10))
                    + [0x7FFF, 0x8000, 0xFFFE, 0xFFFF]
                    + [u for u in range(0xC00, 0x10000) if table[u] != u],
                )

    def test_unmount_frees_what_the_mount_allocated(self):
        """ExFreeUpper gives back the block ExLoadUpper allocated, with its size, once."""
        h = self.h
        self.mount(python_upper())
        address, size = h.get("ExUpper"), h.get("ExUpperSize")
        self.assertEqual(size, 512 * 2 + 257 * 2 + 8 * h.get("ExRanges", 2))
        h.run("ExFreeUpper")
        h.run("ExFreeUpper")
        self.assertEqual(self.freed, [(address, size)])
        self.assertEqual(h.get("ExUpper"), 0)

    def test_without_memory_the_rules_fold(self):
        """When the table does not fit in memory none is kept and the built-in rules fold."""
        h = self.h
        self.mount(python_upper(), fail_alloc=True)
        self.assertEqual(h.get("ExUpper"), 0)
        for unit, want in ((0x61, 0x41), (0xE9, 0xC9), (0x436, 0x416), (0x131, 0x49)):
            self.assertEqual(h.run("ExUpperUnit", d0=unit), want, hex(unit))

    def test_an_unreadable_table_is_not_kept(self):
        """A read error on the table leaves no table in memory."""
        h = self.h
        h.fail = "read"
        self.mount(python_upper())
        self.assertEqual(h.get("ExUpper"), 0)

    def test_both_valid_endings_are_taken(self):
        """A table may end in an FFFF run up to the last unit or with the literal mapping FFFF of unit FFFF; both are kept and fold."""
        table = python_upper()
        run = compress(table)
        self.assertEqual(run[-2], 0xFFFF)
        table[0xFFFE] = 0xFF00
        literal = compress(table)
        self.assertEqual(literal[-2:], [0xFF00, 0xFFFF])
        for words, want in ((run, python_upper()), (literal, table)):
            self.h.close()
            self.h = Handler(self.image)
            self.mount(None, data=encode(words))
            self.assertNotEqual(self.h.get("ExUpper"), 0, hex(words[-1]))
            for unit in (0x61, 0x436, 0x1F00, 0xFF41, 0xFFFE, 0xFFFF):
                self.assertEqual(self.h.run("ExUpperUnit", d0=unit), want[unit], hex(unit))

    def test_malformed_tables_are_not_used(self):
        """An empty, odd, cut, overlong or overshooting table, a wrong TableChecksum or other ASCII mappings leave no table: the built-in rules fold."""
        table = python_upper()
        words = compress(table)
        last_run = max(i for i in range(len(words) - 1) if words[i] == 0xFFFF)
        overshoot = list(words)
        overshoot[last_run + 1] += 1
        ascii = list(table)
        ascii[ord("q")] = ord("q")
        data = encode(words)
        cases = {
            "empty": dict(data=data, length=0),
            "odd": dict(data=data + b"\0", length=len(data) + 1),
            "ends in a run marker": dict(data=encode(words[: last_run + 1])),
            "ends before the last unit": dict(data=encode(words[:last_run])),
            "run past the last unit": dict(data=encode(overshoot)),
            "entry past the last unit": dict(data=encode(words + [0x41])),
            "wrong checksum": dict(data=data, checksum=table_checksum(data) ^ 1),
            "other ASCII mapping": dict(data=encode(compress(ascii))),
        }
        for name, how in cases.items():
            with self.subTest(name):
                self.h.close()
                self.h = Handler(self.image)
                self.mount(None, **how)
                self.assertEqual(self.h.get("ExUpper"), 0)
                for unit, want in ((0x71, 0x51), (0x131, 0x49), (0x1CE, 0x1CE)):
                    self.assertEqual(self.h.run("ExUpperUnit", d0=unit), want, hex(unit))

    def same(self, disk, wanted, routine):
        """ExSameUnits or its exFAT twin on two names from their first byte, as the unit compare of LocateObj calls it."""
        h = self.h
        h.mem.w_block(NAMES, escaped(disk) + b"\0")
        h.mem.w_block(NAMES + 0x200, escaped(wanted) + b"\0")
        h.set("WantedStart", 0)
        h.set("CodePage", 0)
        return h.run(routine, a0=NAMES, a1=NAMES + 0x200, regs={2: 0, 14: NAMES + 0x200})

    def test_exfat_names_compare_through_the_table_and_fat_names_through_the_rules(self):
        """On exFAT two names are the same exactly when the volume's table folds them alike; FAT keeps the built-in rules."""
        table = python_upper()
        for unit in (0xB5, 0x131, 0x17F):
            table[unit] = unit
        self.mount(table)
        cases = (
            ("\u0131.txt", "I.txt", 0, 1),
            ("\u017f.txt", "S.txt", 0, 1),
            ("\u00b5", "\u039c", 0, 1),
            ("\u01ce", "\u01cd", 1, 0),
            ("\u0253", "\u0181", 1, 0),
            ("\u1f00", "\u1f08", 1, 0),
            ("\u0436 big.txt", "\u0416 BIG.TXT", 1, 1),
            ("\u03c3\u03c2", "\u03a3\u03a3", 1, 1),
            ("\u00e9t\u00e9", "\u00c9T\u00c9", 1, 1),
            ("abc", "ABD", 0, 0),
        )
        for disk, wanted, exfat, fat in cases:
            self.assertEqual(
                self.same(disk, wanted, "ExSameUnitsX"), exfat, (disk, wanted, "exFAT")
            )
            self.assertEqual(self.same(disk, wanted, "ExSameUnits"), fat, (disk, wanted, "FAT"))


if __name__ == "__main__":
    unittest.main()
