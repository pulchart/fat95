"""Partition selection from DosType bytes and device-name suffixes."""

import tempfile
import unittest
from pathlib import Path
from typing import ClassVar

from harness import C, Handler, load


class SelectorTests(unittest.TestCase):
    """Selection validates names without changing saved registers."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def setUp(self):
        self.h = h = Handler(self.image)
        self.addCleanup(h.close)
        h.set("DeviceNode", 0x51000)
        h.mem.w32(0x51000 + C["DOL_Name"], 0x52000 >> 2)

    def select(self, name, expected, dos_type=0x464154FF):
        h = self.h
        h.set("DosType", dos_type)
        h.set("PartitionSelector", 77, 1)
        h.mem.w_block(0x52000, bytes([len(name)]) + name.encode("ascii"))
        self.assertEqual(h.run("SetPartSelector"), 218 if expected is None else 0)
        self.assertEqual(h.get("PartitionSelector", 1), 77 if expected is None else expected)
        self.assertEqual(bool(h.cpu.r_sr() & 4), expected is not None)
        for reg in (2, 3, 4, 5, 6, 7, 10, 11, 13):
            self.assertEqual(h.cpu.r_reg(reg), 0x13570000 + reg)

    def test_device_name_uses_only_the_trailing_number(self):
        """Name selectors cover 0..254; absent digits select the first partition."""
        for number in range(255):
            with self.subTest(number=number):
                self.select("CF" + str(number), number + 1)
        for name in ("", "CF", "255x", "999999x", "CF1.", "CF1.x"):
            with self.subTest(name=name):
                self.select(name, 1)
        for name, expected in [
            ("0000000000000", 1),
            ("x255x0", 1),
            ("999999x254", 255),
            ("CF000001", 2),
        ]:
            with self.subTest(name=name):
                self.select(name, expected)

    def test_registration_suffix_does_not_select_a_partition(self):
        """A trailing dot-number suffix is ignored when resolving the partition."""
        for name, expected in [
            ("CF0.1", 1),
            ("CF254.999", 255),
            ("CF255.1", None),
            ("CF.1", 1),
            (".1", 1),
        ]:
            with self.subTest(name=name):
                self.select(name, expected)

    def test_out_of_range_names_fail_without_replacing_the_selector(self):
        """Values above 254, including overflowing digit runs, reject the mount."""
        for name in ("255", "CF255", "CF256", "CF4294967296", "CF" + "9" * 250):
            with self.subTest(name=name):
                self.select(name, None)

    def test_dos_type_byte_ignores_the_device_name(self):
        """Non-marker DosTypes select their low byte regardless of the device name."""
        for number in range(255):
            with self.subTest(number=number):
                self.select("CF99999999999999", number, 0x46415400 | number)


if __name__ == "__main__":
    unittest.main()


RES, ENTRIES, DEVICE = 0x60000, 0x61000, 0x5F000
FAT, DOS = 0x46415400, 0x444F5301


class PickTests(unittest.TestCase):
    """The selector picks the partition.resource entry with that index."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def pick(self, selector, entries):
        """entries: (index, dostype, present, unit, start). Returns FirstBlock or None."""
        h = Handler(self.image)
        try:
            return self._pick(h, selector, entries)
        finally:
            h.close()

    def _pick(self, h, selector, entries):
        h.set("ExecBase", 0x70000)
        h.trap(0x70000 + C["OpenResource"], lambda: h.result(RES))
        h.trap(0x70000 + C["Forbid"], lambda: None)
        h.trap(0x70000 + C["Permit"], lambda: None)
        h.mem.w_block(DEVICE, b"compactflash.device\0")
        h.set("DevName", DEVICE)
        h.set("UnitNumber", 0)
        h.set("PartitionSelector", selector, 1)
        h.set("FirstBlock", 0xDEAD)
        h.mem.w16(RES + 18, 98)
        h.mem.w16(RES + C["PRES_Layout"], 5)
        head, tail = RES + C["PRES_PartList"], RES + C["PRES_PartList"] + 4
        nodes = [ENTRIES + i * 0x100 for i in range(len(entries))]
        h.mem.w32(head, nodes[0] if nodes else tail)
        h.mem.w32(tail, 0)
        for node, succ, (index, dostype, present, unit, start) in zip(
            nodes, nodes[1:] + [tail], entries, strict=True
        ):
            h.mem.w_block(node, bytes(0x100))
            h.mem.w32(node, succ)
            h.mem.w32(node + C["PENT_Device"], DEVICE)
            h.mem.w32(node + C["PENT_Unit"], unit)
            h.mem.w32(node + C["PENT_PartIndex"], index)
            h.mem.w8(node + C["PENT_Flags"], 1 << C["PEB_PRESENT"] if present else 0)
            h.mem.w32(node + C["PENT_StartLBA"], start)
            h.mem.w32(node + C["PENT_BlockCount"], 100)
            h.mem.w32(node + C["PENT_DosType"], dostype)
        found = h.run("svp_pick")
        self.number = h.get("PartitionNum", 2)
        return h.get("FirstBlock") if found else None

    # primary FAT, primary non-FAT, then the first MBR logical at index 4
    CARD: ClassVar[list[tuple]] = [(0, FAT, 1, 0, 1000), (1, DOS, 1, 0, 2000), (4, FAT, 1, 0, 5000)]

    def test_selector_is_index_plus_one(self):
        """CF<n> and FAT\\<n+1> both reach pe_PartIndex n."""
        for selector, want in ((1, 1000), (5, 5000), (2, None), (3, None), (6, None)):
            with self.subTest(selector=selector):
                self.assertEqual(self.pick(selector, self.CARD), want)

    def test_selector_zero_takes_the_lowest_index(self):
        """FAT\\0 on partitioned media falls back to the lowest FAT index."""
        self.assertEqual(self.pick(0, list(reversed(self.CARD))), 1000)
        self.assertEqual(self.number, 1)
        self.assertEqual(self.pick(0, self.CARD[1:]), 5000)
        self.assertEqual(self.number, 5)

    def test_absent_and_other_unit_entries_are_skipped(self):
        """A removed card's entry or another unit's never answers the index."""
        self.assertIsNone(self.pick(5, [(4, FAT, 0, 0, 5000)]))
        self.assertIsNone(self.pick(5, [(4, FAT, 1, 1, 5000)]))
        self.assertEqual(self.pick(5, [(4, FAT, 0, 0, 7), (4, FAT, 1, 0, 5000)]), 5000)


class BlockSizeTests(unittest.TestCase):
    """FirstBlock follows a block size switch; RegisterPartition and
    UnregisterPartition get the same start."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def rescale(self, first, old_shift, new_size):
        h = Handler(self.image)
        try:
            h.set("FirstBlock", first)
            h.set("BlockShift", old_shift, 2)
            h.set("DirtyShift", old_shift, 2)
            h.run("RescaleFirst", d0=new_size)
            return h.get("FirstBlock"), not h.cpu.r_sr() & 4
        finally:
            h.close()

    def test_first_block_follows_the_block_size(self):
        """512 to 4096 divides, 4096 to 512 multiplies, both exactly."""
        self.assertEqual(self.rescale(2048, 9, 4096), (256, True))
        self.assertEqual(self.rescale(0, 9, 4096), (0, True))
        self.assertEqual(self.rescale(256, 12, 512), (2048, True))
        self.assertEqual(self.rescale(2048, 9, 1024), (1024, True))

    def test_unaligned_or_too_large_start_is_refused(self):
        """A start that is no whole number of new blocks, or that overflows, is kept and refused."""
        self.assertEqual(self.rescale(2049, 9, 4096), (2049, False))
        self.assertEqual(self.rescale(0x20000000, 12, 512), (0x20000000, False))

    def test_unregister_passes_the_registered_start(self):
        """After the switch, UnregisterPartition still names the row's start."""
        h = Handler(self.image)
        self.addCleanup(h.close)
        lib, calls = 0x60000, []
        h.set("ExecBase", 0x70000)
        h.trap(0x70000 + C["OpenLibrary"], lambda: h.result(lib))
        h.trap(0x70000 + C["CloseLibrary"], lambda: None)
        h.mem.w16(lib + 16, 66)  # lib_NegSize covers -66
        h.trap(lib - 54, lambda: (calls.append(("register", h.cpu.r_reg(1))), h.result(1)))
        h.trap(lib - 66, lambda: (calls.append(("unregister", h.cpu.r_reg(1))), h.result(1)))
        h.set("DeviceNode", 0x51000)
        h.mem.w32(0x51000 + C["DOL_Name"], 0x52000 >> 2)
        h.mem.w_block(0x52000, b"\x03CF0")
        h.set("PartitionNum", 1, 2)
        h.set("FirstBlock", 2048)
        h.run("PublishViaPtable")
        h.set("FirstBlock", 256)
        h.run("UnregisterViaPtable")
        self.assertEqual(calls, [("register", 2048), ("unregister", 2048)])


class FsTypeTests(unittest.TestCase):
    """The FAT type of a mounted volume goes to ptable through SetPartitionFs."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def cstr(self, h, addr):
        out = bytearray()
        while addr and h.mem.r8(addr):
            out.append(h.mem.r8(addr))
            addr += 1
        return out.decode()

    def test_fat_type_names(self):
        """FATType 0/1/-1/-2 name FAT12/FAT16/FAT32/exFAT, an undecided 2 none."""
        h = Handler(self.image)
        self.addCleanup(h.close)
        names = []
        for fat_type in (0, 1, -1, -2, 2):
            h.set("FATType", fat_type & 0xFFFF, 2)
            h.run("FatFsType")
            names.append(self.cstr(h, h.cpu.r_reg(8)))
        self.assertEqual(names, ["FAT12", "FAT16", "FAT32", "exFAT", ""])

    def call(self, neg_size):
        h = Handler(self.image)
        self.addCleanup(h.close)
        lib, calls = 0x60000, []
        h.set("ExecBase", 0x70000)
        h.trap(0x70000 + C["OpenLibrary"], lambda: h.result(lib))
        h.trap(0x70000 + C["CloseLibrary"], lambda: None)
        h.mem.w16(lib + 16, neg_size)
        h.trap(
            lib - 72,
            lambda: (
                calls.append((h.cpu.r_reg(1), self.cstr(h, h.cpu.r_reg(8)), h.cpu.r_reg(10))),
                h.result(1),
            ),
        )
        h.set("DeviceNode", 0x51000)
        h.set("RegStart", 2048)
        h.mem.w_block(0x53000, b"FAT32\0")
        h.run("FsTypeViaPtable", a0=0x53000)
        return calls

    def test_registered_row_gets_the_name(self):
        """SetPartitionFs gets the registered start, the name and the node."""
        self.assertEqual(self.call(72), [(2048, "FAT32", 0x51000)])

    def test_older_library_is_not_called(self):
        """A ptable.library without the LVO is left alone."""
        self.assertEqual(self.call(68), [])


RESOURCE = 0x6A000  # a FileSystem.resource for RegisterFS, below the exec stubs
ENTRY = 0x6B000  # one FileSysEntry already on its list
OURS = C["FILE_VERSION"] << 16 | C["FILE_REVISION"]


class ResourceTests(unittest.TestCase):
    """RegisterFS keeps the code of an entry as new as fat95 or newer and points an older one at itself."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def register(self, version=None):
        """Run RegisterFS for FAT\\1, with an entry of `version` on the list or none; return d0 and the first entry's fields."""
        h = Handler(self.image)  # only one machine may be live: close it here
        try:
            h.exec_memory()
            h.trap(0x70000 + C["OpenResource"], lambda: h.result(RESOURCE))
            h.trap(0x70000 + C["Forbid"], lambda: None)
            h.trap(0x70000 + C["Permit"], lambda: None)
            head, tail = RESOURCE + C["FSR_List"], RESOURCE + C["FSR_List"] + 4
            h.mem.w_block(RESOURCE, bytes(64))
            if version is None:
                h.mem.w32(head, tail)
                h.mem.w32(head + 8, head)
            else:
                h.mem.w_block(ENTRY, bytes(C["FSE_MySizeof"]))
                h.mem.w32(head, ENTRY)
                h.mem.w32(head + 8, ENTRY)
                h.mem.w32(ENTRY, tail)
                h.mem.w32(ENTRY + 4, head)
                h.mem.w32(ENTRY + C["LN_Name"], 0x6C000)
                h.mem.w32(ENTRY + C["FSE_DosType"], 0x46415401)
                h.mem.w32(ENTRY + C["FSE_Version"], version)
                h.mem.w32(ENTRY + C["FSE_SegList"], 0x1234)
            d0 = h.run("RegisterFS", regs={0: 0x46415401, 14: 0x70000})
            entry = h.mem.r32(head)
            fields = {
                k: h.mem.r32(entry + C[k])
                for k in ("LN_Name", "FSE_Version", "FSE_PatchFlags", "FSE_SegList", "FSE_GlobVec")
            }
            return d0, entry, fields
        finally:
            h.close()

    def test_new_entry_holds_this_code(self):
        """Without an entry for the DosType RegisterFS adds one with this version and code."""
        d0, entry, f = self.register()
        self.assertNotEqual(entry, ENTRY)
        self.assertEqual((f["FSE_Version"], f["FSE_SegList"]), (OURS, d0))

    def test_older_entry_points_at_this_code(self):
        """An entry of an older fat95 gets this code, version, flags and name, the old segment stays loaded."""
        own = self.register()[0]
        d0, entry, f = self.register(OURS - 1)
        self.assertEqual((entry, d0, f["FSE_SegList"], f["FSE_Version"]), (ENTRY, own, own, OURS))
        self.assertEqual((f["FSE_PatchFlags"], f["FSE_GlobVec"]), (0x190, 0xFFFFFFFF))
        self.assertNotEqual(f["LN_Name"], 0x6C000)

    def test_same_or_newer_entry_keeps_its_code(self):
        """An entry of the same version or a newer one keeps its segment, version and name."""
        for version in (OURS, OURS + 1, (OURS & 0xFFFF0000) + 0x10000):
            with self.subTest(version=hex(version)):
                d0, entry, f = self.register(version)
                self.assertEqual((entry, d0, f["FSE_SegList"]), (ENTRY, 0x1234, 0x1234))
                self.assertEqual((f["FSE_Version"], f["LN_Name"]), (version, 0x6C000))


class RegistrationTests(unittest.TestCase):
    """A ROM-resident fat95 registers one FileSysEntry per DosType it serves."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def test_init_registers_fat_and_exf_with_the_device_schemes(self):
        """FAT\\0..FAT\\12 cover partition indexes 0..11, then 0x464154FF; EXF\\0..EXF\\12 and 0x455846FF follow."""
        h = Handler(self.image)
        self.addCleanup(h.close)
        seen = []
        h.stub("RegisterFS", lambda: (seen.append(h.cpu.r_reg(0)), h.result(0)))
        h.run("InitCode", regs={4: 0x1234, 5: 0x5678})
        self.assertEqual(
            seen,
            [0x46415400 | n for n in range(13)]
            + [0x464154FF]
            + [0x45584600 | n for n in range(13)]
            + [0x455846FF],
        )
        self.assertEqual((h.cpu.r_reg(4), h.cpu.r_reg(5)), (0x1234, 0x5678))
