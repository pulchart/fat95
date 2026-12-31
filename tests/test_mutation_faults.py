"""Failed FAT access stops mutation and reports failure to file operations."""

import struct
import tempfile
import unittest
from pathlib import Path

from harness import C, GLOBALS, Handler, WINDOW, load


class MutationFaultTests(unittest.TestCase):
    """Unreadable FAT windows must not become successful deletes or resizes."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.image = load(Path(tmp.name) / "handler.hunk")

    def setUp(self):
        self.h = h = Handler(self.image)
        self.addCleanup(h.close)
        self.reads = []
        h.set("LastCluster", 5000)
        h.set("FreeClusters", 10)
        h.set("NextFreeCluster", 4096)

        def read():
            self.reads.append(h.cpu.r_reg(0))
            h.result(0)

        h.stub("_Read", read)

    def file(self):
        h = self.h
        handle, lock = 0x52000, 0x53000
        tail = GLOBALS + C["FileList"] + 4
        h.set("FileList", handle)
        h.mem.w32(handle, tail)
        h.mem.w32(tail, 0)
        h.mem.w32(handle + C["XFH_XLock"], lock)
        h.mem.w32(handle + C["XFH_Cluster"], 4096)
        h.mem.w16(lock + C["XL_OpenCnt"], 1)
        h.mem.w32(lock + C["XL_Volume"], h.get("VolumeNode"))
        h.mem.w32(lock + C["XL_FilePos"], 1023)
        h.mem.w32(lock + C["XL_FileChain"], 4096)
        h.mem.w32(lock + C["XL_MSDE"] + C["MSDE_FSize"], 1024)
        h.mem.w16(lock + C["XL_MSDE"] + C["MSDE_1L"], 4096)
        h.set("ClusterShift", 0, 2)
        h.set("ClusterMask", 511)
        return handle, lock

    def resize(self, handle, size):
        h, shim = self.h, 0x58000
        code = b"".join(
            b"\x2f\x3c" + struct.pack(">I", value) for value in (0xFFFFFFFF, size, handle)
        )
        code += b"\x4e\xb9" + struct.pack(">I", h.syms["SetFileSize"])
        code += b"\xde\xfc\x00\x0c\x4e\x75"
        h.mem.w_block(shim, code)
        h.syms["resize_call"] = shim
        return h.run("resize_call")

    def unchanged_allocation(self):
        h = self.h
        self.assertEqual(h.get("FreeClusters"), 10)
        self.assertEqual(h.get("NextFreeCluster"), 4096)
        self.assertEqual(h.get("NewFlags", 2), 0)
        self.assertEqual(h.get("ErrorNum", 2), 225)
        self.assertEqual(len(self.reads), 2)

    def test_free_chain_stops_before_failed_entry(self):
        """An unreadable first link frees nothing and returns false."""
        self.assertEqual(self.h.run("FreeChain", d0=4096), 0)
        self.unchanged_allocation()

    def test_failed_free_keeps_an_unset_allocation_hint(self):
        """A first-link failure preserves NextFreeCluster=0 instead of publishing -1."""
        h = self.h
        h.set("NextFreeCluster", 0)
        self.assertEqual(h.run("FreeChain", d0=4096), 0)
        self.assertEqual(h.get("NextFreeCluster"), 0)
        self.assertEqual(h.get("FreeClusters"), 10)

    def test_free_chain_counts_only_the_successfully_freed_prefix(self):
        """A later read error retains prefix accounting without claiming rollback."""
        h = self.h
        address = WINDOW + C["F32B_Data"] + 4095 * 4
        h.mem.w_block(address, (4096).to_bytes(4, "little"))

        # Let eviction finish; the subsequent window read fails on both copies.
        def flush():
            h.mem.w32(WINDOW + C["F32B_Flags"], 0)
            h.set("NewFlags", 0, 2)
            h.result(0xFFFFFFFF)

        h.stub("WriteFAT", flush)
        self.assertEqual(h.run("FreeChain", d0=4095), 0)
        self.assertEqual(h.mem.r32(address), 0)
        self.assertEqual(h.get("FreeClusters"), 11)
        self.assertEqual(h.get("NextFreeCluster"), 4095)
        self.assertEqual(h.get("ErrorNum", 2), 225)
        self.assertEqual(len(self.reads), 2)

    def test_delete_keeps_object_metadata_after_failed_free(self):
        """FreeObj fails without clearing the file size, first cluster or append hint."""
        h = self.h
        _, lock = self.file()
        h.stub("TouchXLock", lambda: h.result(0xFFFFFFFF))
        before = bytes(h.mem.r_block(lock, C["XL_Sizeof"]))
        self.assertEqual(h.run("FreeObj", a0=lock), 0)
        self.assertEqual(bytes(h.mem.r_block(lock, C["XL_Sizeof"])), before)
        self.unchanged_allocation()

    def check_resize_failure(self, size):
        h = self.h
        handle, lock = self.file()
        h.stub("TouchXLock", lambda: h.result(0xFFFFFFFF))
        before = bytes(h.mem.r_block(lock, C["XL_Sizeof"]))
        fh_before = bytes(h.mem.r_block(handle, C["XFH_Sizeof"]))
        self.assertEqual(self.resize(handle, size), 0xFFFFFFFF)
        self.assertEqual(bytes(h.mem.r_block(lock, C["XL_Sizeof"])), before)
        self.assertEqual(bytes(h.mem.r_block(handle, C["XFH_Sizeof"])), fh_before)
        self.unchanged_allocation()

    def test_zero_truncate_preserves_metadata_on_read_error(self):
        """Truncate-to-zero keeps metadata when the first FAT lookup fails."""
        self.check_resize_failure(0)

    def test_nothing_is_freed_while_the_entry_still_uses_it(self):
        """Resize and delete fail and free nothing when the directory entry can not be written."""
        h = self.h
        handle, lock = self.file()
        h.stub("TouchXLock", lambda: h.result(0))
        h.stub("ClusterAt", lambda: h.result(4096))
        h.stub("NextCluster", lambda: h.result(4097))
        for name in ("PutFATEntry", "FreeChain"):
            h.stub(name, lambda name=name: self.fail(name))
        before = bytes(h.mem.r_block(lock, C["XL_Sizeof"]))
        for size in (0, 512):
            self.assertEqual(self.resize(handle, size), 0xFFFFFFFF)
            self.assertEqual(bytes(h.mem.r_block(lock, C["XL_Sizeof"])), before)
        h.stub("WriteXMSDE", lambda: h.result(0))
        for name in ("FreeObj", "RemoveObj"):
            self.assertEqual(h.run(name, a0=lock), 0)
            self.assertEqual(bytes(h.mem.r_block(lock, C["XL_Sizeof"])), before)

    def test_partial_truncate_does_not_cut_at_a_failed_lookup(self):
        """Boundary lookup failure writes no false EOC and reports the read error."""
        self.check_resize_failure(512)

    def test_growth_does_not_report_old_size_as_success_on_read_error(self):
        """Growth reports failure, rather than partial disk-full success, on read error."""
        self.check_resize_failure(1536)

    def test_disk_full_growth_still_returns_the_partially_allocated_size(self):
        """Disk full after one new cluster retains the established partial-resize result."""
        h = self.h
        handle, lock = self.file()
        calls = []

        def extend():
            calls.append(h.cpu.r_reg(0))
            if len(calls) == 1:
                h.result(4097)
            else:
                h.set("ErrorNum", 221, 2)
                h.result(0xFFFFFFFF)

        h.stub("ExtendChain", extend)
        h.stub("NextCluster", lambda: h.result(0xFFFFFFFF))  # 4096 is the last one
        self.assertEqual(self.resize(handle, 2048), 1536)
        self.assertEqual(calls, [4096, 4097])
        self.assertEqual(h.mem.r32(lock + C["XL_MSDE"] + C["MSDE_FSize"]), 1536)
        self.assertEqual(h.mem.r32(lock + C["XL_FileChain"]), 4097)
        self.assertEqual(h.mem.r32(lock + C["XL_FilePos"]), 1535)
        self.assertEqual(h.mem.r16(handle + C["XFH_Changed"]), 1)
        self.assertEqual(h.get("ErrorNum", 2), 221)
        self.assertEqual(h.get("WriteFault", 2), 0)

    def test_missing_fat_does_not_turn_stale_disk_full_into_partial_resize(self):
        """Missing FAT during growth returns failure even after an earlier disk-full error."""
        h = self.h
        handle, lock = self.file()
        h.set("FATBuffer", 0)
        h.set("ErrorNum", 221, 2)
        self.assertEqual(self.resize(handle, 1536), 0xFFFFFFFF)
        self.assertEqual(h.mem.r32(lock + C["XL_MSDE"] + C["MSDE_FSize"]), 1024)
        self.assertEqual(h.mem.r16(handle + C["XFH_Changed"]), 0)
        self.assertEqual(h.get("ErrorNum", 2), 225)
        self.assertEqual(h.get("WriteFault", 2), 1)

    def test_allocation_rejects_media_change_before_marking_new_cluster(self):
        """A generation change after lookup prevents marking and restores the free count."""
        h = self.h

        def read():
            count = h.cpu.r_reg(1)
            h.mem.w_block(h.cpu.r_reg(9), bytes(count * 512))
            h.set("MediaGeneration", h.get("MountGeneration") + 1)
            h.result(count)

        h.stub("_Read", read)
        self.assertEqual(h.run("ExtendChain", d0=0), 0xFFFFFFFF)
        self.assertEqual(h.get("FreeClusters"), 10)
        self.assertEqual(h.get("NextFreeCluster"), 4096)
        self.assertEqual(h.get("NewFlags", 2), 0)
        self.assertEqual(h.get("ErrorNum", 2), 225)

    def test_failed_predecessor_write_reports_failure_after_allocating_cluster(self):
        """A failed predecessor-window reload reports failure; the allocated cluster stays counted."""
        h = self.h
        address = WINDOW + C["F32B_Data"]
        h.mem.w_block(address + 4095 * 4, (0xFFFFFFF).to_bytes(4, "little"))

        def read():
            self.reads.append(h.cpu.r_reg(0))
            if len(self.reads) == 1:
                count = h.cpu.r_reg(1)
                h.mem.w_block(h.cpu.r_reg(9), bytes(count * 512))
                h.result(count)
            else:
                h.result(0)

        def flush():
            h.mem.w32(WINDOW + C["F32B_Flags"], 0)
            h.set("NewFlags", 0, 2)
            h.result(0xFFFFFFFF)

        h.stub("_Read", read)
        h.stub("WriteFAT", flush)
        self.assertEqual(h.run("ExtendChain", d0=4095), 0xFFFFFFFF)
        self.assertEqual(h.get("FreeClusters"), 9)
        self.assertEqual(h.get("NextFreeCluster"), 4096)
        self.assertEqual(h.get("ErrorNum", 2), 225)
        self.assertEqual(h.get("WriteFault", 2), 1)
        self.assertEqual(len(self.reads), 3)

    def test_entry_write_failure_latches_and_replaces_stale_disk_full(self):
        """A refused mutation invalidates scan success and replaces stale disk-full status."""
        h = self.h
        h.set("MediaGeneration", h.get("MountGeneration") + 1)
        for kind in (0, 1, 0xFFFF):
            with self.subTest(fat_type=kind):
                h.set("FATType", kind, 2)
                h.set("WriteFault", 0, 2)
                h.set("ErrorNum", 221, 2)
                h.set("CheckComplete", 1, 2)
                self.assertEqual(h.run("PutFATEntry", d0=2, d1=0), 0)
                self.assertEqual(h.get("WriteFault", 2), 1)
                self.assertEqual(h.get("CheckComplete", 2), 0)
                self.assertEqual(h.get("ErrorNum", 2), 225)
                self.assertEqual(h.get("NewFlags", 2), 0)

    def test_failed_exfat_gap_fill_restores_the_handle_without_io(self):
        """A failed zero fill in front of an exFAT write puts handle, append pointer and valid data length back and keeps the write error."""
        handle_fields = ("XFH_CurrentPos", "XFH_PosHi", "XFH_Cluster")
        lock_fields = ("XL_FilePos", "XL_FilePosHi", "XL_FileChain")
        valid_fields = ("XMSDE_VDL", "XMSDE_VDLHi")
        # (name, size low/high, contiguous, state before, state the failed fill leaves or None, bytes written);
        # a state is the handle fields, the lock fields and the valid data length, low word first
        cases = (
            ("fails at once", (1536, 0), False, (1024, 0, 4, 1024, 0, 4, 0, 0), None, 0),
            (
                "fails half way",
                (1536, 0),
                False,
                (1024, 0, 4, 1024, 0, 4, 0, 0),
                (512, 0, 3, 512, 0, 3, 512, 0),
                512,
            ),
            (
                "above 4 GiB",
                (0x600, 3),
                True,
                (0x400, 3, 4, 0x400, 3, 4, 0xFFFFF000, 1),
                (0x10000, 2, 0x800082, 0x10000, 2, 0x800082, 0x10000, 2),
                0x11000,
            ),
        )
        for name, (size, size_hi), contiguous, before, moved, written in cases:
            with self.subTest(name):
                self.h.close()  # one vamos machine at a time
                h = self.h = Handler(self.image)
                self.addCleanup(h.close)
                handle, lock = self.file()
                h.set("ExecBase", 0x70000)
                h.trap(0x70000 + C["AllocMem"], lambda h=h: h.result(0x80000))  # the zero buffer
                h.trap(0x70000 + C["FreeMem"], lambda h=h: h.result(0))
                h.set("FATType", 0xFFFE, 2)
                h.set("BlockShift", 9, 2)
                h.set("DirtyShift", 9, 2)
                h.mem.w32(lock + C["XL_MSDE"] + C["MSDE_FSize"], size)
                h.mem.w32(lock + C["XL_MSDE"] + C["XMSDE_SizeHi"], size_hi)
                h.mem.w16(lock + C["XL_MSDE"] + C["MSDE_1L"], 2)
                h.mem.w8(lock + C["XL_MSDE"] + C["MSDE_unused1"], int(contiguous))

                def put(state, h=h, handle=handle, lock=lock):
                    for field, value in zip(handle_fields, state[:3], strict=True):
                        h.mem.w32(handle + C[field], value)
                    for field, value in zip(lock_fields, state[3:6], strict=True):
                        h.mem.w32(lock + C[field], value)
                    for field, value in zip(valid_fields, state[6:], strict=True):
                        h.mem.w32(lock + C["XL_MSDE"] + C[field], value)

                def state(h=h, handle=handle, lock=lock):
                    return (
                        tuple(h.mem.r32(handle + C[f]) for f in handle_fields)
                        + tuple(h.mem.r32(lock + C[f]) for f in lock_fields)
                        + tuple(h.mem.r32(lock + C["XL_MSDE"] + C[f]) for f in valid_fields)
                    )

                calls = []

                def write(calls=calls, h=h, moved=moved, written=written):
                    calls.append(h.cpu.r_reg(0))
                    if moved:
                        put(moved)
                    h.set("ErrorNum", 225, 2)
                    h.result(written)

                put(before)
                h.stub("WriteToFile", write)
                h.stub("NextCluster", lambda h=h: h.result(C["FAT_READ_ERROR"]))
                self.assertEqual(h.run("ExFillGap", a2=handle), 0)
                self.assertEqual(len(calls), 1)  # the fill reached the write
                self.assertEqual(h.get("ErrorNum", 2), 225)
                self.assertEqual(state(), before)


if __name__ == "__main__":
    unittest.main()
