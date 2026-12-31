"""A directory block that fails while an exFAT entry set is rewritten makes the change fail."""

import tempfile
import unittest
from pathlib import Path

from harness import C, Handler, load

LOCK, BLOCKS, BUFFER = 0x53000, 0x54000, 0x5C000
OLD, NEW = 10, 20  # directory blocks of the set before and after it moves
GUID = bytes.fromhex("ee05fcc46d19944da76eeb80c43987df")


class MetaFaults(unittest.TestCase):
    """ExSetMeta reports a failed write and leaves a set that had to move where it was."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def setUp(self):
        self.h = h = Handler(self.image)
        self.addCleanup(h.close)
        self.unreadable = None  # block that fails..
        self.writes = 0  # ..after this many changed entries
        self.changed = 0
        h.set("FATType", 0xFFFE, 2)
        h.stub("ReadDirBlock", self.read)
        h.stub("BlockChanged", self.change)
        h.stub("NextBlock", lambda: h.result(h.cpu.r_reg(0) + 1))
        h.stub("ExFindSlots", self.slots)

    def address(self, block):
        return BLOCKS + (block - OLD) * 512

    def read(self):
        h, block = self.h, self.h.cpu.r_reg(0)
        if block == self.unreadable and self.changed >= self.writes:
            h.set("ErrorNum", 225, 2)
            return h.result(0)
        h.cpu.w_reg(8, BUFFER)
        h.result(self.address(block))

    def change(self):
        self.changed += 1

    def slots(self):
        """Free entries: the last one of block NEW and the next block."""
        self.h.cpu.w_reg(1, 480)
        self.h.result(NEW)

    def entry(self, block, offset):
        return bytes(self.h.mem.r_block(self.address(block) + offset, 32))

    def object(self, own):
        """A file whose set starts with the last two entries of block OLD, with or without an own entry, and gets an owner."""
        h = self.h
        entries = [bytearray(32) for _ in range(4 if own else 3)]
        entries[0][:2] = 0x85, len(entries) - 1
        entries[1][0], entries[1][3] = 0xC0, 1
        entries[2][0], entries[2][2] = 0xC1, ord("a")
        if own:
            entries[3][0] = 0xE0
            entries[3][2:18] = GUID
        h.mem.w_block(BLOCKS, bytes(512 * (NEW + 2 - OLD)))
        h.mem.w_block(self.address(OLD) + 448, b"".join(map(bytes, entries)))
        h.mem.w_block(LOCK, bytes(C["XL_Sizeof"]))
        h.mem.w32(LOCK + C["XL_Parent"], 0x52000)
        h.mem.w32(LOCK + C["XL_Key"], OLD)
        h.mem.w16(LOCK + C["XL_Offset"], 448)
        h.mem.w32(LOCK + C["XL_MSDE"] + C["XMSDE_Owner"], 0x00010002)
        h.mem.w8(LOCK + C["XL_MSDE"] + C["XMSDE_Meta"], 0x80 if own else 0)

    def place(self):
        return self.h.mem.r32(LOCK + C["XL_Key"]), self.h.mem.r16(LOCK + C["XL_Offset"])

    def test_a_readable_directory_takes_the_change(self):
        """Without a fault the set is rewritten in place or moved, and the call succeeds."""
        self.object(own=True)
        self.assertEqual(self.h.run("ExSetMeta", a0=LOCK), 0xFFFFFFFF)
        self.assertEqual(self.place(), (OLD, 448))
        self.object(own=False)
        self.assertEqual(self.h.run("ExSetMeta", a0=LOCK), 0xFFFFFFFF)
        self.assertEqual(self.place(), (NEW, 480))
        self.assertEqual(self.entry(NEW, 480)[0], 0x85)
        self.assertEqual(self.entry(OLD, 448)[0], 0x05, "the old set is free")

    def test_a_fault_in_place_is_reported(self):
        """The second block fails while the set is written where it was."""
        self.object(own=True)
        self.unreadable, self.writes = OLD + 1, 1
        self.assertEqual(self.h.run("ExSetMeta", a0=LOCK), 0)
        self.assertEqual(self.h.get("ErrorNum", 2), 225)
        self.assertEqual(self.place(), (OLD, 448))

    def test_a_fault_while_moving_keeps_the_old_set(self):
        """The new place fails: the old set stays valid, the lock points at it, the entries taken are free again."""
        self.object(own=False)
        before = bytes(self.h.mem.r_block(self.address(OLD), 1024))
        self.unreadable, self.writes = NEW + 1, 1
        self.assertEqual(self.h.run("ExSetMeta", a0=LOCK), 0)
        self.assertEqual(self.h.get("ErrorNum", 2), 225)
        self.assertEqual(self.place(), (OLD, 448))
        self.assertEqual(bytes(self.h.mem.r_block(self.address(OLD), 1024)), before)
        self.assertEqual(self.entry(NEW, 480)[0] & 0x80, 0)

    def test_a_fault_in_the_last_step_is_reported(self):
        """The set is written, then the block fails when the checksum is made."""
        self.object(own=True)
        self.unreadable, self.writes = OLD + 1, 4
        self.assertEqual(self.h.run("ExSetMeta", a0=LOCK), 0)
        self.assertEqual(self.h.get("ErrorNum", 2), 225)


if __name__ == "__main__":
    unittest.main()
