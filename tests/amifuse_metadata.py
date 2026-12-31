#!/usr/bin/env python3
"""Protection bits, comments, owners, dates, moves and locks through DOS packets, checked against a model of the tree, on FAT12, FAT16, FAT32 and exFAT.

Status: handler-in-the-loop tier. Needs amifuse, dosfstools, exfatprogs and the built handler (make fat95-020).
Run: python3 tests/amifuse_metadata.py [--seeds N] [--first N] [--steps N]"""

import argparse
import datetime
from pathlib import Path
import random
import tempfile
from amifuse_bridge import RawFatBridge, dirty_memory
from amifuse_dosrules import NEW_FILE, OLD_FILE, SHARED, Packets
from amifuse_exfat import bridge, exall, exall_until, parse_fib
from amifuse_images import create_image, verify_image
import exfat_image as ex
from toolchain import ROOT

LOCATE, COPY_DIR, DELETE, RENAME = 8, 19, 16, 17
SET_PROTECT, CREATE_DIR, EXAMINE, EXAMINE_NEXT = 21, 22, 23, 24
SET_COMMENT, PARENT, SET_DATE, SAME_LOCK = 28, 29, 34, 40
FH_FROM_LOCK, MAKE_LINK, READ_LINK = 1026, 1021, 1024
CHANGE_MODE, COPY_DIR_FH, PARENT_FH, EXAMINE_FH, SET_OWNER = 1028, 1030, 1031, 1034, 1036
EXCLUSIVE = 0xFFFFFFFF
ARCHIVE = 0x10
EPOCH = datetime.date(1978, 1, 1)
CHECK_EVERY = 10  # steps
PROFILES = ("fat12_1440", "fat16_32m", "fat32_128m", "exfat")


def days(year, month, day):
    return (datetime.date(year, month, day) - EPOCH).days


class Volume:
    """A mounted image and what differs between FAT and exFAT."""

    def __init__(self, image, driver, profile):
        self.image, self.driver, self.profile = image, driver, profile
        self.exfat = profile == "exfat"
        self.b = None
        if self.exfat:
            ex.mkfs(image, 64 * 1024 * 1024, "META").close()
        else:
            create_image(image, profile)
        self.mount()

    def mount(self):
        self.b = (
            bridge(self.image, self.driver) if self.exfat else RawFatBridge(self.image, self.driver)
        )
        self.p = Packets(self.b)
        self.fib = self.b.vh.alloc.alloc_memory(260, label="fib").addr
        self.stamp = self.b.vh.alloc.alloc_memory(12, label="stamp").addr

    def unmount(self):
        try:
            self.b.shutdown_handler()
        finally:
            self.b.close()

    def check_disk(self):
        if self.exfat:
            ok, report = ex.fsck(self.image)
            assert ok, report
        else:
            verify_image(self.image)

    def remount(self):
        self.unmount()
        self.check_disk()
        self.mount()

    def bits(self, prot):
        """The protection bits Examine returns after SetProtection."""
        if self.exfat:
            return prot
        return prot & 0xB0 | (5 if prot & 5 else 0)

    def date(self, date):
        """The date Examine returns after SetFileDate."""
        day, minute, tick = date
        if day < days(1980, 1, 1):
            day, minute, tick = days(1980, 1, 1), 0, tick % 100
        return day, minute, tick if self.exfat else tick // 100 * 100

    # --- packets, "ok" or the DOS error ---

    def status(self, kind, *args):
        res = self.p.send(kind, *args)
        return "ok" if res[0] else res[1]

    def lock(self, path, mode=SHARED, base=0):
        res = self.p.send(LOCATE, base, path, mode)
        assert res[0], (path, res)
        return res[0]

    def info(self, kind, lock):
        """The FileInfoBlock Examine, ExNext or ExamineFH fills in, or the error."""
        self.b.mem.w_block(self.fib, bytes(260))
        return self.info_again(kind, lock)

    def info_again(self, kind, lock):
        res = self.p.send(kind, lock, self.fib >> 2)
        if not res[0]:
            return res[1]
        raw = bytes(self.b.mem.r_block(self.fib, 260))
        return parse_fib(raw) | {
            "name": raw[9 : 9 + raw[8]].decode("latin-1"),
            "dir": int.from_bytes(raw[4:8], "big", signed=True) > 0,
        }

    def examine(self, path):
        lock = self.lock(path)
        try:
            return self.info(EXAMINE, lock)
        finally:
            self.b.free_lock(lock)

    def set_date(self, path, date, base=0):
        for i, value in enumerate(date):
            self.b.mem.w32(self.stamp + 4 * i, value & 0xFFFFFFFF)
        return self.status(SET_DATE, 0, base, path, self.stamp)

    def protect(self, path, bits, base=0):
        return self.status(SET_PROTECT, 0, base, path, bits)

    def comment(self, path, text, base=0):
        return self.status(SET_COMMENT, 0, base, path, text)

    def owner(self, path, uid, gid):
        return self.status(SET_OWNER, 0, 0, path, uid << 16 | gid)

    def rename(self, old, new, old_base=0, new_base=0):
        return self.status(RENAME, old_base, old, new_base, new)

    def children(self, path):
        """name -> FileInfoBlock through ExNext."""
        lock = self.lock(path)
        try:
            assert self.info(EXAMINE, lock)["dir"], path
            out = {}
            while isinstance(got := self.info_again(EXAMINE_NEXT, lock), dict):
                assert got["name"] not in out, (path, got["name"])
                out[got["name"]] = got
            assert got == 232, (path, got)
            return out
        finally:
            self.b.free_lock(lock)


def now():
    """The day the handler writes, one either side for the time zone."""
    today = (datetime.date.today() - EPOCH).days
    return range(today - 1, today + 2)


class Node:
    def __init__(self, name, parent, is_dir):
        self.name, self.parent, self.dir = name, parent, is_dir
        self.kids, self.data = {}, b""
        self.prot, self.comment, self.owner, self.date = 0, b"", (0, 0), None
        self.touched = False  # maybe, see Model.check

    def path(self):
        return self.name if self.parent.parent is None else self.parent.path() + "/" + self.name

    def inside(self, other):
        node = self
        while node:
            if node is other:
                return True
            node = node.parent
        return False


PATH_MAX = 255  # a packet cannot name more
NAMES = (
    "A.TXT",
    "b.txt",
    "readme",
    "Long file name.text",
    "S\u00fcd \u00e4\u00f6\u00fc.dat",
    "UPPER",
    "two.dots.lha",
    ".hidden",
    "n" * 14 + ".bin",
    "x" * 104,
    "a+b,c;d=[e]",
    "Drawer",
    "Drawer.info",
)


class Model:
    """Random changes to a volume and what must come of them."""

    def __init__(self, v, seed):
        self.v, self.r = v, random.Random(seed)
        self.root = Node("", None, True)
        self.held = []  # (lock, node)
        self.opened = []  # [handle, node, position]
        self.log = []

    def nodes(self):
        out, todo = [], [self.root]
        while todo:
            for kid in todo.pop().kids.values():
                out.append(kid)
                todo.append(kid)
        return out

    def pick(self):
        return self.r.choice(self.nodes() or [None])

    def folder(self):
        dirs = [n for n in self.nodes() if n.dir and len(n.path()) < PATH_MAX - 104]
        return self.r.choice([self.root] + dirs)

    def at(self, folder, name):
        return folder.kids.get(name.lower())

    def join(self, folder, name):
        return name if folder is self.root else folder.path() + "/" + name

    def typed(self, path):
        return path.upper() if self.r.random() < 0.15 and path.isascii() else path

    def busy(self, node):
        return any(n is node for _, n in self.held) or any(o[1] is node for o in self.opened)

    def locked(self, node):
        """Attributes of a file in use do not change, those of a directory do."""
        return self.busy(node) and not node.dir

    def expect(self, got, want, *what):
        self.log.append((*what, got))
        assert got == want, (what, "got", got, "want", want)

    def touch(self, node):
        """A change sets the date and clears the archive bit."""
        node.date = None
        node.prot &= ~ARCHIVE

    def op_create(self):
        folder, name = self.folder(), self.r.choice(NAMES)
        old, path = self.at(folder, name), self.join(folder, name)
        data = self.r.randbytes(self.r.choice((0, 1, 511, 512, 700, 5000, 20000)))
        if old and (old.dir or self.busy(old)):
            want = 212 if old.dir else 202
        elif old and old.prot & 5:
            want = 222  # 223 when the protection bits have an entry of their own
        else:
            want = "ok"
        fh, got = self.v.p.open(path, NEW_FILE)
        if fh:
            if data:
                assert self.v.p.write(fh, data) == len(data)
            self.v.b.close_file(fh)
        self.expect(222 if got == 223 else got, want, "newfile", path, len(data))
        if want == "ok":
            node = old or Node(name, folder, False)
            node.data, node.date = data, None
            node.prot, node.comment, node.owner = 0, b"", (0, 0)
            folder.kids[name.lower()] = node
            self.touch(folder)

    def op_mkdir(self):
        folder, name = self.folder(), self.r.choice(NAMES)
        old, path = self.at(folder, name), self.join(folder, name)
        self.expect(self.v.p.result(CREATE_DIR, 0, path), 203 if old else "ok", "mkdir", path)
        if not old:
            folder.kids[name.lower()] = node = Node(name, folder, True)
            node.prot = ARCHIVE if self.v.exfat else 0
            self.touch(folder)

    def op_protect(self):
        if node := self.pick():
            bits = self.r.choice((0, 1, 4, 5, 8, 0x10, 0x20, 0x40, 0x80, 0xFF, 0xFF00, 0x5A, 2))
            path = node.path()
            want = 202 if self.locked(node) else "ok"
            self.expect(self.v.protect(self.typed(path), bits), want, "protect", path, hex(bits))
            if want == "ok":
                node.prot, node.touched = bits, False

    def op_comment(self):
        if node := self.pick():
            text = self.r.choice((b"", b"x", b"a comment", b"\xe4\xf6\xfc!", b"c" * 79, b"d" * 80))
            want = "ok" if self.v.exfat else 209
            if self.v.exfat and len(text) == 80:
                want = 220
            elif self.v.exfat and self.locked(node):
                want = 202
            path = node.path()
            _, bstr = self.v.b._alloc_bstr(text.decode("latin-1"))
            self.expect(self.v.comment(path, bstr), want, "comment", path, text)
            if want == "ok":
                node.comment = text

    def op_owner(self):
        if node := self.pick():
            uid, gid = self.r.choice(((0, 0), (1, 2), (65535, 65535), (1000, 0)))
            path = node.path()
            want = 209 if not self.v.exfat else 202 if self.locked(node) else "ok"
            self.expect(self.v.owner(path, uid, gid), want, "owner", path, uid, gid)
            if want == "ok":
                node.owner = uid, gid

    def op_date(self):
        if node := self.pick():
            day = self.r.choice(
                (0, 729, 730, 789, 8094, 17000, days(2027, 1, 1), days(2100, 2, 28))
                + (days(2100, 3, 1), days(2107, 12, 31), self.r.randrange(730, 47481))
            )
            date = day, self.r.choice((0, 1439, self.r.randrange(1440))), self.r.randrange(3000)
            path = node.path()
            want = 202 if self.locked(node) else "ok"
            self.expect(self.v.set_date(path, date), want, "date", path, date)
            if want == "ok":
                node.date = self.v.date(date)

    def op_rename(self):
        node = self.pick()
        if not node:
            return
        folder = self.folder() if self.r.random() < 0.7 else node.parent
        name = node.name if self.r.random() < 0.4 else self.r.choice(NAMES)
        if self.r.random() < 0.1:
            name = node.name.swapcase()
        old, new = node.path(), self.join(folder, name)
        longest = max(len(n.path()) for n in self.nodes() if n.inside(node))
        if longest - len(old) + len(new) > PATH_MAX:
            return
        target = self.at(folder, name)
        if target and target is not node:
            want = 203
        elif folder.inside(node):
            want = 202
        else:
            want = "ok"
        self.expect(self.v.rename(self.typed(old), new), want, "rename", old, new)
        if want == 202:  # the new entry was there for a moment
            self.touch(folder)
        if want == "ok":
            self.touch(folder)
            del node.parent.kids[node.name.lower()]
            node.name, node.parent = name, folder
            folder.kids[name.lower()] = node
            node.prot &= ~ARCHIVE

    def op_delete(self):
        if node := self.pick():
            path = node.path()
            if any(n.inside(node) and self.busy(n) for n in self.nodes()):
                want = 202
            elif node.prot & (1 if self.v.exfat else 5):
                want = 222
            else:
                want = 216 if node.kids else "ok"
            self.expect(self.v.status(DELETE, 0, path), want, "delete", path)
            if want == "ok":
                del node.parent.kids[node.name.lower()]
                self.touch(node.parent)

    def op_hold(self):
        if len(self.held) > 3:
            lock, node = self.held.pop(self.r.randrange(len(self.held)))
            self.v.b.free_lock(lock)
            self.log.append(("unlock", node.path()))
        elif node := self.pick():
            self.log.append(("lock", node.path()))
            self.held.append((self.v.lock(node.path()), node))

    def op_open(self):
        if len(self.opened) > 2:
            fh, node, _ = self.opened.pop(self.r.randrange(len(self.opened)))
            self.v.b.close_file(fh)
            self.log.append(("close", node.path()))
        elif (node := self.pick()) and not node.dir:
            fh, got = self.v.p.open(node.path(), OLD_FILE)
            self.expect(got, "ok", "open", node.path())
            self.opened.append([fh, node, 0])

    def op_write(self):
        if self.opened:
            slot = self.r.choice(self.opened)
            fh, node, pos = slot
            if pos > len(node.data) or node.prot & (4 if self.v.exfat else 5):
                return
            data = self.r.randbytes(self.r.choice((1, 100, 513, 9000)))
            self.expect(self.v.p.write(fh, data), len(data), "write", node.path(), pos, len(data))
            node.data = node.data[:pos] + data + node.data[pos + len(data) :]
            slot[2] = pos + len(data)
            node.date = None
            node.prot &= ~ARCHIVE

    def same(self, got, node, how):
        where = (how, node.path())
        assert got["name"] == node.name if "name" in got else True, (where, got["name"])
        written = any(o[1] is node for o in self.opened)  # the close updates the entry
        skip = ARCHIVE if written or node.touched else 0
        assert got["prot"] | skip == self.v.bits(node.prot) | skip, (
            where,
            hex(got["prot"]),
            hex(node.prot),
        )
        assert got["comment"] == node.comment, (where, got["comment"], node.comment)
        assert got["owner"] == node.owner, (where, got["owner"], node.owner)
        if written:
            return
        if node.date:
            assert got["date"] == node.date, (where, got["date"], node.date)
        elif not node.dir:
            assert got["date"][0] in now(), (where, got["date"])
        if "size" in got and not node.dir:
            assert got["size"] == len(node.data), (where, got["size"], len(node.data))

    def check(self, contents=False):
        for _, node, _ in self.opened:  # Examine writes changed entries and touches their directory
            node.parent.date, node.parent.touched = None, True
        todo = [self.root]
        while todo:
            folder = todo.pop()
            path = "" if folder is self.root else folder.path()
            for how, listed in (
                ("exnext", self.v.children(path)),
                ("exall", exall(self.v.b, path)),
            ):
                want = {n.name: n for n in folder.kids.values()}
                assert sorted(listed) == sorted(want), (how, path, sorted(listed), sorted(want))
                for name, got in listed.items():
                    self.same(got, want[name], how)
            for node in folder.kids.values():
                if node.dir:
                    todo.append(node)
                elif contents:
                    assert self.v.p.content(node.path()) == node.data, node.path()
        for lock, node in self.held:
            self.same(self.v.info(EXAMINE, lock), node, "held lock")
            self.parents(self.v.p.send(PARENT, lock), node)
        for fh, node, _ in self.opened:
            arg = self.v.b.mem.r32(fh + 36)
            self.same(self.v.info(EXAMINE_FH, arg), node, "open file")
            self.parents(self.v.p.send(PARENT_FH, arg), node)

    def parents(self, res, node):
        while True:
            node = node.parent
            assert res[0], (node.path() if node.parent else "root", res)
            if node is self.root:
                self.v.b.free_lock(res[0])
                return
            got = self.v.info(EXAMINE, res[0])
            assert got["name"] == node.name, (got["name"], node.path())
            up = self.v.p.send(PARENT, res[0])
            self.v.b.free_lock(res[0])
            res = up

    def release(self):
        while self.held:
            self.v.b.free_lock(self.held.pop()[0])
        while self.opened:
            self.v.b.close_file(self.opened.pop()[0])

    def run(self, steps):
        ops = (
            [self.op_create] * 5
            + [self.op_mkdir] * 3
            + [self.op_rename] * 6
            + [self.op_protect, self.op_date, self.op_comment] * 2
            + [self.op_owner, self.op_hold, self.op_open]
            + [self.op_write, self.op_delete] * 2
        )
        for step in range(1, steps + 1):
            self.r.choice(ops)()
            if step % CHECK_EVERY == 0:
                self.check()
            if step % 60 == 0 or step == steps:
                self.release()
                self.check(contents=True)
                self.v.remount()
                self.log.append(("remount",))
                self.check(contents=True)


def random_tree(driver, profile, seed, steps):
    """Random creates, moves, deletes, attributes, dates, held locks and open files; Examine, ExNext, ExAll and the held locks agree with the model all the way and after a remount."""
    with tempfile.TemporaryDirectory() as d:
        v = Volume(Path(d) / "disk.img", driver, profile)
        model = Model(v, seed)
        try:
            model.run(steps)
        except BaseException:
            print(f"metadata {profile} seed {seed}, the last steps:")
            for entry in model.log[-40:]:
                print("  ", entry)
            raise
        finally:
            v.b.close()


def fat_date(date):
    """MS-DOS date and time of a DateStamp, from Python's calendar."""
    day = EPOCH + datetime.timedelta(date[0])
    return (day.year - 1980) << 9 | day.month << 5 | day.day, (
        date[1] // 60 << 11 | date[1] % 60 << 5 | date[2] // 100
    )


def on_disk(v, name):
    """Attributes, date and time of an 8.3 name in the root, read from the image."""
    if v.exfat:
        with ex.ExFat(v.image) as x:
            entry = x.walk()[name]
            return entry.attrs, entry.mtime >> 16, entry.mtime & 0xFFFF
    raw = Path(v.image).read_bytes()
    stem, _, ext = name.partition(".")
    at = raw.index((stem.ljust(8) + ext.ljust(3)).encode())
    return (
        raw[at + 11],
        int.from_bytes(raw[at + 24 : at + 26], "little"),
        int.from_bytes(raw[at + 22 : at + 24], "little"),
    )


def dates(v):
    """Dates over the whole range come back the same and stand on the disk as other systems read them."""
    v.p.put("DATE.TXT", b"x")
    stamps = [(days(y, m, 1) + d, 0, 0) for y in range(1980, 2108) for m in (1, 3) for d in (-1, 0)]
    stamps += [(days(y, 12, 31), 1439, 2999) for y in range(1980, 2108)]
    stamps += [(days(2027, 1, 1), m, m * 7 % 3000) for m in range(0, 1440, 37)]
    for date in stamps:
        if date[0] >= days(1980, 1, 1):
            assert v.set_date("DATE.TXT", date) == "ok", date
            assert v.examine("DATE.TXT")["date"] == v.date(date), date
    for date in ((days(2028, 2, 29), 754, 1234), (days(2107, 12, 31), 1439, 2950)):
        assert v.set_date("DATE.TXT", date) == "ok"
        v.b.flush_volume()
        assert on_disk(v, "DATE.TXT")[1:] == fat_date(date), date
    # before 1980 and after 2107 the nearest date there is
    v.set_date("DATE.TXT", (0, 5, 0))
    assert v.examine("DATE.TXT")["date"] == (days(1980, 1, 1), 0, 0)
    v.set_date("DATE.TXT", (days(2108, 1, 1), 5, 0))
    assert v.examine("DATE.TXT")["date"] == (days(2107, 12, 31), 1439, 2900)


def attributes(v):
    """Each protection bit lands in the attribute other systems know."""
    v.p.put("ATTR.TXT", b"x")
    for bits, attrs in (
        (0, 0x20),
        (ARCHIVE, 0),
        (0x80, 0x22),
        (0x20, 0x24),
        (5, 0x21),
        (1, 0x21),
        (4, 0x21),
        (0xB5, 0x07),
    ):
        assert v.protect("ATTR.TXT", bits) == "ok"
        assert v.examine("ATTR.TXT")["prot"] == v.bits(bits), hex(bits)
        v.b.flush_volume()
        assert on_disk(v, "ATTR.TXT")[0] == attrs, (hex(bits), hex(on_disk(v, "ATTR.TXT")[0]))


def links(v):
    """There are no links, hard or soft: 209, action not known, and nothing changes."""
    v.p.put("target", b"x")
    lock, before = v.lock("target"), v.p.names()
    _, path = v.b._alloc_bstr("target")
    assert v.status(MAKE_LINK, 0, "hard", lock, 0) == 209
    assert v.status(MAKE_LINK, 0, "soft", path, 1) == 209
    assert v.status(READ_LINK, 0, path, path, 6) == 209
    v.b.free_lock(lock)
    assert v.p.names() == before


def locks(v):
    """Locks and file handles made from one another name the same object, also after a move, and an object in use is not deleted."""
    v.p.result(CREATE_DIR, 0, "from")
    v.p.result(CREATE_DIR, 0, "to")
    v.p.put("from/file", b"contents")
    fh, _ = v.p.open("from/file", OLD_FILE)
    arg = v.b.mem.r32(fh + 36)
    copies = [v.lock("from/file"), v.p.send(COPY_DIR_FH, arg)[0]]
    copies.append(v.p.send(COPY_DIR, copies[0])[0])
    assert all(copies), copies
    assert v.status(LOCATE, 0, "from/file", EXCLUSIVE) == 202
    assert v.rename("from/file", "to/moved") == "ok"
    for lock in copies:
        assert v.info(EXAMINE, lock)["name"] == "moved"
        up = v.p.send(PARENT, lock)[0]
        assert v.info(EXAMINE, up)["name"] == "to"
        v.b.free_lock(up)
    assert v.p.b.read_handle(fh, 100) == b"contents"
    assert v.status(DELETE, 0, "to/moved") == 202
    assert v.status(DELETE, 0, "from") == "ok"
    for lock in copies:
        v.b.free_lock(lock)
    v.b.close_file(fh)
    lock = v.lock("to/moved", EXCLUSIVE)
    assert v.status(LOCATE, 0, "to/moved", SHARED) == 202
    v.b.free_lock(lock)
    # a drawer someone is in keeps its lock through a move of the drawer above
    v.p.result(CREATE_DIR, 0, "to/deep")
    v.p.result(CREATE_DIR, 0, "other")
    inside = v.lock("to/deep")
    assert v.rename("to", "other/to") == "ok"
    v.p.put("other/to/deep/new", b"1")
    for path in ("new", "//to/moved"):
        v.b.free_lock(v.lock(path, base=inside))
    assert v.rename("//to/moved", "back", inside, inside) == "ok"
    assert v.p.content("other/to/deep/back") == b"contents"
    v.b.free_lock(inside)


def paths(v):
    """An empty path component is the parent directory, the slash that ends a name is none."""
    for name in ("a", "a/b", "a/b/c", "a/s"):
        assert v.p.result(CREATE_DIR, 0, name) == "ok"
    v.p.put("a/b/f", b"x")
    root, inside, file = v.lock(""), v.lock("a/b/c"), v.lock("a/b/f")
    top = v.info(EXAMINE, root)["name"]

    def name(base, path):
        lock, error = v.p.send(LOCATE, base, path, SHARED)[:2]
        if not lock:
            return error
        found = v.info(EXAMINE, lock)["name"]
        v.b.free_lock(lock)
        return found

    for base, path, want in (
        (inside, "", "c"),
        (inside, "/", "b"),
        (inside, "//", "a"),
        (inside, "///", top),
        (inside, "////", 205),
        (inside, "/f", "f"),
        (inside, "//s", "s"),
        (inside, "//s/", "s"),
        (file, "/", "b"),
        (file, "/c", "c"),
        (0, "/", 205),
        (0, "a/", "a"),
        (0, "a//", top),
        (0, "a/b//s", "s"),
        (0, "a//b", 205),
        (0, "x:a/b/", "b"),
        (0, "x:/", 205),
    ):
        assert name(base, path) == want, (path, name(base, path), want)
    assert v.p.result(CREATE_DIR, 0, "new/") == "ok"
    assert v.p.result(CREATE_DIR, inside, "//n2/") == "ok"
    assert v.p.result(CREATE_DIR, inside, "/") == 203
    assert sorted(v.children("")) == ["a", "new"]
    assert sorted(v.children("a")) == ["b", "n2", "s"]
    for lock in (root, inside, file):
        v.b.free_lock(lock)


def long_comments(v):
    """ExNext goes on when a program turns the name and a comment of full length into C strings in the FileInfoBlock."""
    if not v.exfat:
        return  # FAT holds no comments
    names = {f"file {i:02}": chr(65 + i) * 79 for i in range(20)}
    for name, comment in names.items():
        v.p.put(name, b"")
        assert v.comment(name, comment) == "ok"
    lock = v.lock("")
    v.info(EXAMINE, lock)
    out = {}
    while isinstance(got := v.info_again(EXAMINE_NEXT, lock), dict):
        assert got["name"] not in out, got["name"]
        out[got["name"]] = got["comment"].decode()
        for field in (8, 144):
            text = bytes(v.b.mem.r_block(v.fib + field, 1 + v.b.mem.r8(v.fib + field)))
            v.b.mem.w_block(v.fib + field, text[1:] + b"\0")
    v.b.free_lock(lock)
    assert got == 232 and out == names, (got, out)


def no_owner(v):
    """A file without an owner has owner 0 in a FileInfoBlock that held another one."""
    lock = v.lock("")
    for name in ("one", "two"):
        v.p.put(name, b"")
    file = v.lock("one")
    v.b.mem.w_block(v.fib, b"\xff" * 260)
    assert v.info_again(EXAMINE, file)["owner"] == (0, 0)
    v.info(EXAMINE, lock)
    for _ in range(2):
        v.b.mem.w32(v.fib + 224, 0x12345678)
        assert v.info_again(EXAMINE_NEXT, lock)["owner"] == (0, 0)
    v.info(EXAMINE, file)
    for _ in range(2):
        assert v.info_again(EXAMINE_NEXT, file) == 212  # not a directory, however often
    v.b.free_lock(file)
    v.b.free_lock(lock)


def onto_directory(v):
    """MODE_NEWFILE on a directory, empty or not, is refused with 212, object is not of required type."""
    v.p.result(CREATE_DIR, 0, "empty")
    v.p.result(CREATE_DIR, 0, "full")
    v.p.put("full/file", b"x")
    for name in ("empty", "full", ""):
        assert v.p.try_open(name, NEW_FILE) == 212, name
    assert {n: i["dir"] for n, i in v.children("").items()} == {"empty": True, "full": True}


def full_volume(v):
    """With no cluster left renames, moves, attributes, comments and dates work or fail cleanly, nothing gets lost."""
    v.p.result(CREATE_DIR, 0, "Drawer")
    data = {}
    for i in range(24):
        data[f"name {i:02} of a file"] = bytes([i]) * 700
    for name, content in data.items():
        v.p.put(name, content)
    fh, _ = v.p.open("filler", NEW_FILE)
    for size in (1 << 20, 4096, 512):
        while v.p.write(fh, bytes(size)) == size:
            pass
    v.b.close_file(fh)
    done = {"ok": 0, "failed": 0}
    for i, name in enumerate(list(data)):
        new = ("Drawer/" if i % 2 else "") + "a longer name than before " * (i % 4) + f"n{i}"
        got = v.rename(name, new)
        assert got in ("ok", 221), (name, new, got)
        if got == "ok":
            data[new] = data.pop(name)
            name = new
        done["ok" if got == "ok" else "failed"] += 1
        assert v.protect(name, 0x42) in ("ok", 221, 220), name
        _, text = v.b._alloc_bstr("c" * 79)
        assert v.comment(name, text) in ("ok", 209, 220, 221), name
        assert v.set_date(name, (17000, 1, 0)) == "ok", name
    for name, content in data.items():
        assert v.p.content(name) == content, name
    assert v.status(DELETE, 0, "filler") == "ok"
    v.remount()
    for name, content in data.items():
        assert v.p.content(name) == content, name
        assert v.examine(name)["date"] == (17000, 1, 0), name
    return done


def full_root(v):
    """In a FAT16 root without a free entry a rename to a name of the same length works or fails cleanly with 232, no more entries in directory."""
    names = []
    while True:
        name = f"F{len(names)}.TXT"
        got = v.p.try_open(name, NEW_FILE)
        if got != "ok":
            assert got == 232, got
            break
        names.append(name)
    for old, new in ((names[0], "a much longer name than the old one"), (names[1], "N1.TXT")):
        got = v.rename(old, new)
        assert got in ("ok", 232), (new, got)
        assert v.p.try_open(new if got == "ok" else old, OLD_FILE) == "ok", (old, new, got)
        assert len(v.p.names()) == len(names), (old, new, got)
    return got


def far_directory(driver):
    """A directory beyond 128 GBytes of a volume, or with clusters exactly 128 GBytes apart, is listed whole through ExAll, call after call."""
    list_far(driver, first=150 * 1024**3, step=64 * 1024)
    list_far(driver, first=2 * 1024**3, step=128 * 1024**3)


def list_far(driver, first, step):
    """List a directory of two clusters, the first at byte first of the clusters, the second step bytes on."""
    names = [f"file number {i:03} with a long name.txt" for i in range(400)]
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "far.img"
        with ex.mkfs(image, 200 * 1024**3, "FAR", cluster_kib=32) as x:
            x.allocate = lambda count, contiguous=True, spread=1: reserve(
                x, first // x.cluster_size, step // x.cluster_size, count
            )
            x.mkdir("Drawer", clusters=2)
            for name in names:
                x.add_file("Drawer/" + name, b"")
        b = bridge(image, driver)
        try:
            assert sorted(exall(b, "Drawer")) == names
            b.shutdown_handler()
        finally:
            b.close()


def read_errors(driver):
    """A listing cut short by a read error ends with 225, not a DOS disk, through ExNext and ExAll, and names nothing twice."""
    names = [f"file number {i:03} with a long name.txt" for i in range(400)]
    with tempfile.TemporaryDirectory() as d:
        image = Path(d) / "faulty.img"
        with ex.mkfs(image, 200 * 1024**3, "FAULTY", cluster_kib=4) as x:
            step = 8 * 1024**3 // x.cluster_size  # each FAT entry in a block of its own
            x.allocate = lambda count, contiguous=True, spread=1: reserve(x, 100000, step, count)
            x.mkdir("Drawer", clusters=16)
            for name in names:
                x.add_file("Drawer/" + name, b"")
        for lister in (exall_until, exnext_until):
            failed = after = 0
            while True:
                b = bridge(image, driver)
                try:
                    left = [after]

                    def fault(io, left=left):
                        left[0] -= 1
                        return left[0] == -1

                    b.locate(0, "Drawer")  # reads what the listing does not have to
                    b.backend._fat95_read_fault = fault
                    got, error = lister(b, "Drawer")
                    b.backend._fat95_read_fault = None
                finally:
                    b.close()
                if left[0] >= 0:
                    assert error == 232 and sorted(got) == names, (lister, after, error)
                    break
                assert error == 225, (lister, after, error, len(got))
                assert set(got) < set(names), (lister, after)
                failed += 1
                after += 1 + after // 4
            assert failed > 4, (lister, failed)


def exnext_until(b, path):
    """The names ExNext lists, and the DOS error that ended the listing."""
    lock, error = b.locate(0, path)
    assert lock, (path, error)
    fib = b.vh.alloc.alloc_memory(260, label="fib").addr
    p = Packets(b)
    assert p.send(EXAMINE, lock, fib >> 2)[0]
    out = {}
    while True:
        res = p.send(EXAMINE_NEXT, lock, fib >> 2)
        if not res[0]:
            b.free_lock(lock)
            return out, res[1]
        raw = bytes(b.mem.r_block(fib + 8, 108))
        name = raw[1 : 1 + raw[0]].decode("latin-1")
        assert name not in out, name
        out[name] = True


def reserve(x, first, step, count):
    """count clusters, step apart from first on."""
    found = [first + i * step for i in range(count)]
    for cluster in found:
        assert not x.bit_get(cluster), cluster
        x.bit_set(cluster, True)
    return found


CASES = (
    dates,
    attributes,
    long_comments,
    no_owner,
    links,
    locks,
    paths,
    onto_directory,
    full_volume,
    full_root,
)


def fixed(driver, profile):
    for check in CASES:
        if check is full_root and profile != "fat16_32m":
            continue
        with tempfile.TemporaryDirectory() as d:
            v = Volume(Path(d) / "disk.img", driver, profile)
            try:
                check(v)
                v.unmount()
                v.check_disk()
            except BaseException:
                print(f"metadata {profile}: {check.__name__} failed")
                raise
            finally:
                v.b.close()


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--driver", type=Path, default=ROOT / "dist/l/68020/fat95")
    ap.add_argument("--profile", choices=PROFILES, action="append")
    ap.add_argument("--seeds", type=int, default=2, help="random trees per file system")
    ap.add_argument("--first", type=int, default=0, help="the first seed")
    ap.add_argument("--steps", type=int, default=180)
    ap.add_argument("--check-every", type=int, default=10, help="steps between two checks")
    args = ap.parse_args()
    global CHECK_EVERY
    CHECK_EVERY = args.check_every
    with dirty_memory():
        for profile in args.profile or PROFILES:
            fixed(args.driver, profile)
            if profile == "exfat":
                far_directory(args.driver)
                read_errors(args.driver)
            for seed in range(args.first, args.first + args.seeds):
                random_tree(args.driver, profile, seed, args.steps)
            print(f"metadata {profile}: ok")


if __name__ == "__main__":
    main()
