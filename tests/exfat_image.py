"""exFAT fixtures and the independent oracle: images start from mkfs.exfat, a pure-Python writer adds files and directories (contiguous, fragmented, long names, sparse files above 4 GiB), and a pure-Python reader lists and verifies the result. Images are unpartitioned regular files; never pass a device path.

Status: library for the handler-in-the-loop tier. Needs exfatprogs (mkfs.exfat, fsck.exfat)."""

from dataclasses import dataclass
from itertools import pairwise
from pathlib import Path
import struct
import subprocess

FREE_FAT = 0
EOC = 0xFFFFFFFF
BAD = 0xFFFFFFF7
SECONDARY_CHAIN = 0x02  # GeneralSecondaryFlags: NoFatChain
SECONDARY_ALLOC = 0x01


def dos_stamp(year=2026, month=10, day=25, hour=12, minute=30, second=10):
    """exFAT 32-bit timestamp (date in the high word)."""
    return (year - 1980) << 25 | month << 21 | day << 16 | hour << 11 | minute << 5 | second // 2


def entry_checksum(entries):
    """SetChecksum over a whole entry set, skipping bytes 2 and 3."""
    total = 0
    data = b"".join(entries)
    for i, byte in enumerate(data):
        if i in (2, 3):
            continue
        total = (((total << 15) | (total >> 1)) & 0xFFFF) + byte & 0xFFFF
    return total


def name_hash(units):
    """NameHash over the up-cased UTF-16LE name."""
    total = 0
    for unit in units:
        for byte in struct.pack("<H", unit):
            total = (((total << 15) | (total >> 1)) & 0xFFFF) + byte & 0xFFFF
    return total


def boot_checksum(region):
    """32-bit checksum over the first 11 sectors, skipping VolumeFlags and PercentInUse."""
    total = 0
    for i, byte in enumerate(region):
        if i in (106, 107, 112):
            continue
        total = (((total << 31) | (total >> 1)) & 0xFFFFFFFF) + byte & 0xFFFFFFFF
    return total


def mkfs(path, size, label="", cluster_kib=None, sector=None, boundary_mib=None):
    """Create a sparse image of size bytes and format it with mkfs.exfat."""
    path = Path(path)
    with path.open("wb") as image:
        image.truncate(size)
    cmd = ["mkfs.exfat"]
    if label:
        cmd += ["-L", label]
    if cluster_kib:
        mib, rest = divmod(cluster_kib, 1024)
        cmd += ["-c", f"{cluster_kib}K" if rest else f"{mib}M"]
    if sector:
        cmd += ["-s", str(sector)]
    if boundary_mib:
        cmd += ["-b", f"{boundary_mib}M"]
    subprocess.run(cmd + [str(path)], check=True, capture_output=True)
    return ExFat(path)


def fsck(path):
    """fsck.exfat verdict: (ok, output)."""
    result = subprocess.run(
        ["fsck.exfat", "-n", str(path)], capture_output=True, text=True, timeout=300
    )
    return result.returncode == 0, result.stdout + result.stderr


@dataclass
class Entry:
    name: str
    is_dir: bool
    size: int
    valid: int
    first: int
    flags: int
    attrs: int
    mtime: int
    set_pos: tuple  # (cluster, offset) of the 0x85 entry, for diagnostics
    extras: tuple = ()  # raw entries behind the name entries
    ten_ms: tuple = (0, 0)  # Create10msIncrement, LastModified10msIncrement
    raw: tuple = ()  # every entry of the set as read

    @property
    def contiguous(self):
        return bool(self.flags & SECONDARY_CHAIN)


class ExFat:
    """Read/write access to an exFAT image file."""

    def __init__(self, path):
        self.path = Path(path)
        self.f = self.path.open("r+b")
        boot = self.read(0, 512)
        if boot[3:11] != b"EXFAT   ":
            raise ValueError("not exFAT")

        def u32(o):
            return struct.unpack_from("<I", boot, o)[0]

        self.volume_length = struct.unpack_from("<Q", boot, 72)[0]
        self.fat_offset, self.fat_length = u32(80), u32(84)
        self.heap_offset, self.cluster_count = u32(88), u32(92)
        self.root = u32(96)
        self.sector = 1 << boot[108]
        self.spc = 1 << boot[109]
        self.cluster_size = self.sector * self.spc
        self._load_special()

    def close(self):
        self.f.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    # raw access ---------------------------------------------------------

    def read(self, offset, size):
        self.f.seek(offset)
        return self.f.read(size)

    def write(self, offset, data):
        self.f.seek(offset)
        self.f.write(data)

    def cluster_offset(self, cluster):
        return (self.heap_offset + (cluster - 2) * self.spc) * self.sector

    def read_cluster(self, cluster):
        return self.read(self.cluster_offset(cluster), self.cluster_size)

    def write_cluster(self, cluster, data):
        assert len(data) == self.cluster_size
        self.write(self.cluster_offset(cluster), data)

    # FAT and bitmap -------------------------------------------------------

    def fat_get(self, cluster):
        return struct.unpack("<I", self.read(self.fat_offset * self.sector + cluster * 4, 4))[0]

    def fat_set(self, cluster, value):
        self.write(self.fat_offset * self.sector + cluster * 4, struct.pack("<I", value))

    def chain(self, first, size=None, contiguous=False):
        """Clusters of an object; contiguous objects need their size."""
        if contiguous:
            count = -(-size // self.cluster_size)
            return list(range(first, first + count))
        out, cluster = [], first
        while 2 <= cluster < self.cluster_count + 2 and len(out) <= self.cluster_count:
            out.append(cluster)
            cluster = self.fat_get(cluster)
            if cluster in (EOC, BAD) or cluster >= 0xFFFFFFF8:
                break
        return out

    def _load_special(self):
        self.bitmap_first = self.bitmap_len = self.upcase_first = self.upcase_len = None
        self.label = ""
        for entry in self._raw_root_entries():
            kind = entry[0]
            if kind == 0x81:
                self.bitmap_first = struct.unpack_from("<I", entry, 20)[0]
                self.bitmap_len = struct.unpack_from("<Q", entry, 24)[0]
            elif kind == 0x82:
                self.upcase_first = struct.unpack_from("<I", entry, 20)[0]
                self.upcase_len = struct.unpack_from("<Q", entry, 24)[0]
            elif kind == 0x83:
                self.label = entry[2 : 2 + entry[1] * 2].decode("utf-16-le")
        table = self.read(self.cluster_offset(self.upcase_first), self.upcase_len)
        self.upcase = list(range(0x10000))
        i, pos = 0, 0
        words = struct.unpack("<%dH" % (len(table) // 2), table)
        while i < len(words):
            if words[i] == 0xFFFF and i + 1 < len(words):
                pos += words[i + 1]
                i += 2
            else:
                self.upcase[pos] = words[i]
                pos += 1
                i += 1

    def _raw_root_entries(self):
        for cluster in self.chain(self.root):
            data = self.read_cluster(cluster)
            for i in range(0, len(data), 32):
                if data[i] == 0:
                    return
                yield data[i : i + 32]

    def bit_get(self, cluster):
        index = cluster - 2
        byte = self.read(self.cluster_offset(self.bitmap_first) + index // 8, 1)[0]
        return bool(byte >> (index % 8) & 1)

    def bit_set(self, cluster, value):
        index = cluster - 2
        pos = self.cluster_offset(self.bitmap_first) + index // 8
        byte = self.read(pos, 1)[0]
        byte = byte | 1 << (index % 8) if value else byte & ~(1 << (index % 8)) & 0xFF
        self.write(pos, bytes([byte]))

    def free_clusters(self):
        count = 0
        data = self.read(self.cluster_offset(self.bitmap_first), self.bitmap_len)
        for index in range(self.cluster_count):
            if not data[index // 8] >> (index % 8) & 1:
                count += 1
        return count

    def allocate(self, count, contiguous=True, spread=1):
        """Reserve clusters; spread > 1 leaves gaps between fragments."""
        found, cluster = [], 2
        while len(found) < count:
            if cluster >= self.cluster_count + 2:
                raise RuntimeError("image full")
            if not self.bit_get(cluster):
                if contiguous and found and found[-1] != cluster - 1:
                    found = []
                found.append(cluster)
                cluster += 1 if contiguous else spread
            else:
                if contiguous:
                    found = []
                cluster += 1
        for c in found:
            self.bit_set(c, True)
        return found

    # directory entry sets ---------------------------------------------------

    def upper(self, name):
        units = struct.unpack(
            "<%dH" % (len(name.encode("utf-16-le")) // 2), name.encode("utf-16-le")
        )
        return [self.upcase[u] for u in units]

    def entry_set(
        self, name, attrs, first, size, valid, flags, stamp=None, extras=(), ten_ms=(0, 0)
    ):
        units = struct.unpack(
            "<%dH" % (len(name.encode("utf-16-le")) // 2), name.encode("utf-16-le")
        )
        stamp = dos_stamp() if stamp is None else stamp
        names = []
        for i in range(0, len(units), 15):
            chunk = list(units[i : i + 15]) + [0] * (15 - len(units[i : i + 15]))
            names.append(struct.pack("<BB15H", 0xC1, 0, *chunk))
        count = 1 + len(names) + len(extras)
        file_entry = struct.pack(
            "<BBHHHIIIBBbbb7x", 0x85, count, 0, attrs, 0, stamp, stamp, stamp, *ten_ms, 0, 0, 0
        )
        stream = (
            bytes([0xC0, flags, 0, len(units)])
            + struct.pack("<H", name_hash(self.upper(name)))
            + b"\0\0"
            + struct.pack("<Q", valid)
            + b"\0\0\0\0"
            + struct.pack("<IQ", first, size)
        )
        assert len(stream) == 32 and len(file_entry) == 32
        entries = [file_entry, stream] + names + list(extras)
        total = entry_checksum(entries)
        entries[0] = entries[0][:2] + struct.pack("<H", total) + entries[0][4:]
        return entries

    def dir_clusters(self, entry):
        """Cluster list of a directory given as an Entry, or the root for None."""
        if entry is None:
            return self.chain(self.root)
        return self.chain(entry.first, entry.size, entry.contiguous)

    def _find_slots(self, clusters, need):
        """Offset (cluster index, byte offset) of `need` free slots in a row, or None."""
        run = []
        for ci, cluster in enumerate(clusters):
            data = self.read_cluster(cluster)
            for off in range(0, len(data), 32):
                if data[off] & 0x80 == 0:
                    run.append((ci, off))
                    if len(run) == need:
                        return run
                else:
                    run = []
        return None

    def add_entry(self, parent, name, attrs, first, size, valid, flags, extras=(), ten_ms=(0, 0)):
        """Append a file or directory entry set to a directory (Entry or None for root)."""
        entries = self.entry_set(
            name, attrs, first, size, valid, flags, extras=extras, ten_ms=ten_ms
        )
        clusters = self.dir_clusters(parent)
        slots = self._find_slots(clusters, len(entries))
        while slots is None:
            clusters = self._grow_dir(parent, clusters)
            slots = self._find_slots(clusters, len(entries))
        for (ci, off), entry in zip(slots, entries, strict=True):
            data = bytearray(self.read_cluster(clusters[ci]))
            data[off : off + 32] = entry
            self.write_cluster(clusters[ci], bytes(data))
        return slots[0]

    def _grow_dir(self, parent, clusters):
        new = self.allocate(1)[0]
        self.write_cluster(new, bytes(self.cluster_size))
        if parent is None or not parent.contiguous:
            self.fat_set(clusters[-1], new)
            self.fat_set(new, EOC)
        elif new != clusters[-1] + 1:
            raise RuntimeError("contiguous directory cannot grow here")
        if parent is not None:
            parent.size += self.cluster_size
            parent.valid = parent.size
            self._rewrite_stream(parent)
        return clusters + [new]

    def _rewrite_stream(self, entry):
        """Update size fields of a directory's own entry set."""
        parent, off = entry.parent_slot
        clusters = self.dir_clusters(parent)
        # Stream entry is the second slot of the set.
        stream_slot = off[1]
        sdata = bytearray(self.read_cluster(clusters[stream_slot[0]]))
        s = stream_slot[1]
        sdata[s + 8 : s + 16] = struct.pack("<Q", entry.valid)
        sdata[s + 24 : s + 32] = struct.pack("<Q", entry.size)
        self.write_cluster(clusters[stream_slot[0]], bytes(sdata))
        self._fix_checksum(parent, off)

    def _fix_checksum(self, parent, slots):
        clusters = self.dir_clusters(parent)
        entries = []
        for ci, off in slots:
            entries.append(self.read_cluster(clusters[ci])[off : off + 32])
        total = entry_checksum(entries)
        ci, off = slots[0]
        data = bytearray(self.read_cluster(clusters[ci]))
        data[off + 2 : off + 4] = struct.pack("<H", total)
        self.write_cluster(clusters[ci], bytes(data))

    # high level helpers ------------------------------------------------------

    def _locate(self, path):
        parent = None
        for part in [p for p in path.split("/") if p][:-1]:
            found = [e for e in self.listdir(parent) if e.name == part and e.is_dir]
            if not found:
                raise FileNotFoundError(path)
            parent = found[0]
        return parent, path.split("/")[-1]

    def mkdir(self, path, clusters=1, contiguous=False):
        parent, name = self._locate(path)
        chain = self.allocate(clusters, contiguous=contiguous or clusters == 1, spread=2)
        for c in chain:
            self.write_cluster(c, bytes(self.cluster_size))
        if not contiguous:
            for a, b in pairwise(chain):
                self.fat_set(a, b)
            self.fat_set(chain[-1], EOC)
        size = clusters * self.cluster_size
        flags = SECONDARY_ALLOC | (SECONDARY_CHAIN if contiguous else 0)
        self.add_entry(parent, name, 0x10, chain[0], size, size, flags)

    def add_file(
        self,
        path,
        data=b"",
        size=None,
        contiguous=True,
        fat_chain=False,
        spread=2,
        fill=None,
        valid=None,
        extras=(),
        ten_ms=(0, 0),
    ):
        """Create a file. data is written; size makes a sparse file of that length; valid sets ValidDataLength; extras are raw entries behind the names; ten_ms are the 10 ms increments of the creation and change time."""
        parent, name = self._locate(path)
        length = len(data) if size is None else size
        count = -(-length // self.cluster_size)
        first = 0
        if count:
            chain = self.allocate(count, contiguous=contiguous, spread=spread)
            first = chain[0]
            if not contiguous or fat_chain:
                for a, b in pairwise(chain):
                    self.fat_set(a, b)
                self.fat_set(chain[-1], EOC)
            if data:
                for i, cluster in enumerate(chain):
                    part = data[i * self.cluster_size : (i + 1) * self.cluster_size]
                    self.write_cluster(cluster, part.ljust(self.cluster_size, b"\0"))
            if fill is not None:
                for position, blob in fill:
                    self._write_chain(chain, position, blob)
        flags = SECONDARY_ALLOC | (SECONDARY_CHAIN if contiguous and not fat_chain else 0)
        if not count:
            flags = 0
        self.add_entry(
            parent,
            name,
            0x20,
            first,
            length,
            length if valid is None else valid,
            flags,
            extras,
            ten_ms,
        )

    def _write_chain(self, chain, position, blob):
        while blob:
            index, within = divmod(position, self.cluster_size)
            piece = blob[: self.cluster_size - within]
            self.write(self.cluster_offset(chain[index]) + within, piece)
            blob = blob[len(piece) :]
            position += len(piece)

    # reading -------------------------------------------------------------------

    def listdir(self, parent=None):
        """Entries of a directory (None = root), verifying every set checksum."""
        clusters = self.dir_clusters(parent)
        out = []
        slots = []
        for ci, cluster in enumerate(clusters):
            data = self.read_cluster(cluster)
            for off in range(0, len(data), 32):
                slots.append((ci, off, data[off : off + 32]))
        i = 0
        while i < len(slots):
            ci, off, raw = slots[i]
            if raw[0] == 0:
                break
            if raw[0] == 0x85:
                count = raw[1]
                group = [s[2] for s in slots[i : i + 1 + count]]
                stored = struct.unpack_from("<H", raw, 2)[0]
                if entry_checksum(group) != stored:
                    raise ValueError(f"bad SetChecksum at {ci},{off}")
                stream = group[1]
                units = b"".join(g[2:32] for g in group[2:])
                length = stream[3]
                name = units[: length * 2].decode("utf-16-le")
                (valid,) = struct.unpack_from("<Q", stream, 8)
                first, size = struct.unpack_from("<IQ", stream, 20)
                (hash_stored,) = struct.unpack_from("<H", stream, 4)
                if hash_stored != name_hash(self.upper(name)):
                    raise ValueError(f"bad NameHash for {name}")
                (attrs,) = struct.unpack_from("<H", raw, 4)
                (mtime,) = struct.unpack_from("<I", raw, 12)
                entry = Entry(
                    name,
                    bool(attrs & 0x10),
                    size,
                    valid,
                    first,
                    stream[1],
                    attrs,
                    mtime,
                    ((ci, off), None),
                    tuple(group[2 + -(-length // 15) :]),
                    (raw[20], raw[21]),
                    tuple(group),
                )
                entry.parent_slot = (parent, [(s[0], s[1]) for s in slots[i : i + 1 + count]])
                out.append(entry)
                i += 1 + count
            else:
                i += 1
        return out

    def read_file(self, entry, offset=0, size=None):
        """Bytes of a file, zeros from ValidDataLength on; sizes above memory limits are the caller's problem."""
        size = entry.size - offset if size is None else size
        chain = self.chain(entry.first, entry.size, entry.contiguous)
        out = bytearray()
        position = offset
        while len(out) < size:
            index, within = divmod(position, self.cluster_size)
            take = min(size - len(out), self.cluster_size - within)
            out += self.read(self.cluster_offset(chain[index]) + within, take)
            position += take
        keep = max(0, min(size, entry.valid - offset))
        out[keep:] = bytes(size - keep)
        return bytes(out)

    def walk(self, parent=None, prefix=""):
        """Flat {path: Entry} of the whole tree."""
        out = {}
        for entry in self.listdir(parent):
            out[prefix + entry.name] = entry
            if entry.is_dir:
                out.update(self.walk(entry, prefix + entry.name + "/"))
        return out
