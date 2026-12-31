#!/usr/bin/env python3
"""fat95 under AmigaOS and AROS in WinUAE (A1200 or A600): PC floppies through
mfm.device and IDE disks with FAT and exFAT partitions.

    run.py --os NAME [--config FILE] [--scenario NAME ...] [--work DIR]
    run.py --list

Runs in an amiga-winuae OS image (make test-integration): AMIGA_SYSTEM is the
system directory, AMIGA_KICKSTART the ROM, AMIGA_KICKSTART_EXT its second half
and AMIGA_HD_CONTROLLER the WinUAE controller for disks, if any. --os names
the OS profile of the config, its settings and scenarios. Preparation copies the system directory and puts fat95, dd, install95,
lsfsres and the test tools (smoke, noreq and nodisk from make) on it. Each scenario
gets its own medium image, mountlist and steps; the guest writes its findings
to the host directory OUT:, and the host checks them and the image. Exit 0
when every scenario passes.
"""

import argparse
import contextlib
import hashlib
import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

import fatnames
import yaml
from scenarios import SCENARIOS

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent  # relative paths in the config start here
BOOT_LIMIT = 60  # seconds to the first line in OUT:log.txt
PART_START = 2048
PART_SLACK = 2048  # blocks after the partition: 3.1 scsi.device loses the CHS remainder

# the repository's own builds, used unless the config names others
BUILDS = {
    "fat95": "dist/l/68020/fat95",
    "dd": "dist/c/dd",
    "install95": "dist/l/install95",
    "lsfsres": "dist/c/lsfsres",
    "debug95": "dist/c/debug95",
    "ptable": "dist/libs/full/68020/ptable.library",  # make with PTABLE= puts it there
}
PATH_KEYS = ("fat95", "dd", "install95", "lsfsres", "debug95", "ptable", "work")
SMOKE = ROOT / "build/tools/smoke"  # make smoke
NOREQ = ROOT / "build/tools/noreq"  # make noreq
NODISK = ROOT / "build/tools/nodisk"  # make nodisk
FSST_URL = "https://aminet.net/disk/misc/FileSystemStressTest.lha"
FSST_SHA256 = "33cdc3e7462459874c2674d89b2e9d79e9b445acf380bea2c309fc1066078c05"
FSST = ROOT / "build/fsst/FileSystemStressTest"
# the fat95 of the last release, for the Installer scenario
OLD_FAT95_URL = "https://github.com/pulchart/fat95/releases/download/v20261115/fat95.v20261115.lha"
OLD_FAT95_SHA256 = "0493cea074caccda415716ff0035fad06ee88a86e61a1e48419f89afed36e758"
OLD_FAT95 = ROOT / "build/deps/fat95-4.2"
STAGE = ROOT / "build/stage"  # make stage: the tree of the release archive
DISPLAY = 99  # the X server of a scenario with gui steps

sys.path.insert(0, str(ROOT / "tools"))
import parse_debug95  # noqa: E402

STARTUP = """SetPatch >NIL:
FailAt 200
MakeDir RAM:T RAM:ENV
Assign >NIL: ENV: RAM:ENV
Assign >NIL: T: RAM:T
Echo "start" >OUT:log.txt
noreq
Execute OUT:steps
Echo "DONE" >OUT:done
"""

MOUNTLIST = """{name}:
FileSystem = {handler}
Device = {device}
Unit = {unit}
Flags = 0
LowCyl = 0
HighCyl = {highcyl}
Surfaces = {surfaces}
BlocksPerTrack = {bpt}
BlockSize = 512
Buffers = 50
BufMemType = 1
BootPri = 0
Stacksize = {stack}
Priority = 5
GlobVec = -1
Mask = 0xfffffffe
MaxTransfer = {max_transfer:#x}
DosType = {dostype}
{control}#
"""


def sh(*a, **k):
    return subprocess.run([str(x) for x in a], check=True, capture_output=True, **k)


def fetch(url, sha256, dest):
    """An lha archive, checked and unpacked once into the directory dest.
    Unpacked beside it and renamed into place, so profiles running side by
    side never see half an archive."""
    if dest.exists():
        return
    data = urllib.request.urlopen(url).read()
    if hashlib.sha256(data).hexdigest() != sha256:
        sys.exit("%s: unexpected SHA-256" % url)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix=dest.name + ".", dir=dest.parent))
    tmp.chmod(0o755)
    lha = tmp / url.rsplit("/", 1)[-1]
    lha.write_bytes(data)
    sh("lha", "-xqw=%s" % tmp, lha)
    # lha keeps the archive's owner, a foreign uid outside the container
    sh("chown", "-R", "%d:%d" % (os.getuid(), os.getgid()), tmp)
    try:
        tmp.rename(dest)
    except OSError:  # another profile got there first
        shutil.rmtree(tmp)


def fsst():
    """FileSystemStressTest from Aminet, fetched once into build/fsst."""
    fetch(FSST_URL, FSST_SHA256, FSST.parent)
    return FSST


def old_fat95(tier):
    """fat95 of the last release for a CPU tier, fetched once into build/deps."""
    fetch(OLD_FAT95_URL, OLD_FAT95_SHA256, OLD_FAT95)
    return OLD_FAT95 / "fat95/l" / tier / "fat95"


def prepare(cfg, osc, work, stress):
    """The boot volume, a copy of the system directory; returns the WinUAE
    line that attaches it."""
    sysdir = work / "boot"
    shutil.copytree(os.environ["AMIGA_SYSTEM"], sysdir, symlinks=True)
    subprocess.run(["chmod", "-R", "u+w", str(sysdir)], check=True)  # an ISO tree is read-only
    payload = [
        (NOREQ, "C/noreq"),
        (SMOKE, "C/smoke"),
        (NODISK, "C/nodisk"),
        (cfg["dd"], "C/dd"),
        (cfg["install95"], "C/install95"),
        (cfg["lsfsres"], "C/lsfsres"),
        (cfg["fat95"], "L/fat95"),
    ]
    if osc.get("ptable", True):  # fat95 reads partition tables through it
        payload.append((cfg["ptable"], "Libs/ptable.library"))
    if stress:
        payload.append((fsst(), "C/fsst"))
    for src, dest in payload:
        shutil.copyfile(src, sysdir / dest)
    startup = STARTUP if osc.get("setpatch", True) else STARTUP.replace("SetPatch >NIL:\n", "")
    (sysdir / "S/Startup-Sequence").write_text(startup)
    return ["filesystem2=rw,Boot:Boot:%s,10" % sysdir]


def fat_volume(path, fs, sectors, payload, cluster=None):
    """A FAT volume image (mtools) with payload.bin on it, or an empty exFAT one."""
    path.unlink(missing_ok=True)
    if fs == "exfat":
        with path.open("wb") as f:
            f.truncate(sectors * 512)
        sh("mkfs.exfat", "-L", "EXFAT", *(["-c", cluster] if cluster else []), path)
        return
    bits = fs[3:]
    extra = ["-s", "1"] if bits == "32" else []
    sh("mkfs.fat", "-C", "-F", bits, *extra, "-n", fs.upper(), path, sectors // 2)
    tmp = path.with_suffix(".payload")
    tmp.write_bytes(payload)
    sh("mcopy", "-i", path, tmp, "::payload.bin")
    tmp.unlink()


def medium(d, sc, payload, cfg, osc):
    """The medium image, the volume start and the mountlist fields for it
    (None when the OS mounts the volume from an RDB)."""
    if sc["medium"] == "floppy":
        img = d / "pc.img"
        sh("mkfs.fat", "-C", "-F", "12", "-f", "2", "-r", "112", "-s", "2", "-S", "512",
           "-g", "2/9", "-n", "FAT12", img, 720)  # fmt: skip
        tmp = d / "payload.tmp"
        tmp.write_bytes(payload)
        sh("mcopy", "-i", img, tmp, "::payload.bin")
        tmp.unlink()
        return (
            img,
            0,
            dict(device="mfm.device", unit=1, highcyl=79, surfaces=2, bpt=9, dostype="0x46415400"),
        )
    fs, mbrtype, sectors = sc["layout"]
    cluster = sc.get("cluster")
    hdf = d / "disk.hdf"
    if mbrtype == "rdb":  # fat95 in the RDB; the OS mounts FA0 itself
        transfer = ["max_transfer=%d" % osc["max_transfer"]] if "max_transfer" in osc else []
        dostype = "0x455846FF" if fs == "exfat" else "0x464154FF"  # EXF\xff selects as FAT\xff does
        sh("rdbtool", "-f", hdf, "create", "size=%d" % ((sectors + 256) * 512), "+", "init", "rdb_cyls=8", "+",
           "fsadd", cfg["fat95"], "dostype=" + dostype, "version=99.0",
           "stack_size=%d" % osc.get("stack", 8192), "+",
           "add", "name=FA0", "size=100%", "dostype=" + dostype, "bs=512", "automount=1", *transfer)  # fmt: skip
        info = sh("rdbtool", hdf, "list", text=True).stdout
        part = next(line.split() for line in info.splitlines() if line.startswith("Partition: #0"))
        cyl_blks = int(info.split("cyl_blks=")[1].split()[0])
        start, blocks = int(part[3]) * cyl_blks, int(part[5])
        vol = d / "part.img"
        fat_volume(vol, fs, blocks, payload, cluster)
        sh(
            "dd",
            "if=%s" % vol,
            "of=%s" % hdf,
            "bs=512",
            "seek=%d" % start,
            "conv=notrunc,sparse",
            "status=none",
        )
        vol.unlink()
        return hdf, start, None
    if mbrtype is None:  # superfloppy: the volume starts at block 0
        fat_volume(hdf, fs, sectors, payload, cluster)
        # an unpartitioned medium is as large as the mountlist says
        return hdf, 0, dict(highcyl=sectors - 1, surfaces=1, bpt=1, dostype="0x464154FF")
    with hdf.open("wb") as f:
        f.truncate((PART_START + sectors + PART_SLACK) * 512)
    table = "label: dos\nstart=%d, size=%d, type=%x\n" % (PART_START, sectors, mbrtype)
    subprocess.run(
        ["sfdisk", "-q", str(hdf)], input=table, text=True, check=True, capture_output=True
    )
    part = d / "part.img"
    fat_volume(part, fs, sectors, payload, cluster)
    sh("dd", "if=%s" % part, "of=%s" % hdf, "bs=1M", "seek=%d" % (PART_START // 2048), "conv=notrunc,sparse",
       "status=none")  # fmt: skip
    part.unlink()
    return hdf, PART_START, dict(highcyl=0, surfaces=1, bpt=1, dostype="0x464154FF")


def winuae_pids(pgid):
    """Live WinUAE processes in the process group of xvfb-run."""
    pids = []
    for d in Path("/proc").iterdir():
        try:
            stat = (d / "stat").read_text()
        except OSError:
            continue
        name, f = stat[stat.index("(") + 1 : stat.rindex(")")], stat[stat.rindex(")") + 2 :].split()
        if name == "winuae" and f[0] != "Z" and int(f[2]) == pgid:  # state, pgrp
            pids.append(int(d.name))
    return pids


def stop(p):
    # WinUAE first, so it exits cleanly before Xvfb goes
    for pid in winuae_pids(p.pid):
        with contextlib.suppress(ProcessLookupError):
            os.kill(pid, 15)
    for _ in range(30):
        if not winuae_pids(p.pid):
            break
        time.sleep(0.1)
    for sig in (15, 9):  # the emulator can outlive SIGTERM once the guest hangs
        try:
            os.killpg(p.pid, sig)
        except ProcessLookupError:
            break
        time.sleep(3)
    p.wait()


class Result:
    def __init__(self, cfg, d, image, start, dev, payload, up):
        self.cfg, self.d, self.out, self.image, self.start, self.dev = (
            cfg,
            d,
            d / "out",
            image,
            start,
            dev,
        )
        self.payload, self.up = payload, up

    def image_free(self):
        """Free clusters on the image, None when fsck finds errors."""
        with self.partition().open("rb") as f:
            exfat = f.read(11)[3:] == b"EXFAT   "
        if exfat:
            if not self.fsck_exfat():
                return None
            with self._exfat() as v:
                return v.free_clusters()
        r = subprocess.run(
            ["fsck.fat", "-n", "-v", str(self.partition())], capture_output=True, text=True
        )
        if r.returncode:
            return None
        used, total = r.stdout.rsplit(" clusters", 1)[0].rsplit(" ", 1)[1].split("/")
        return int(total) - int(used)

    def handler_free(self):
        """FreeClusters from the debug95 dump taken at the end."""
        try:
            layout = parse_debug95.Layout(parse_debug95.VARS)
            return parse_debug95.Dump(self.out / "debug95_end.dump", layout).expr("FreeClusters")
        except Exception, SystemExit:
            return None

    def text(self, name):
        p = self.out / name
        return p.read_text(errors="replace") if p.exists() else ""

    def _bytes(self, name):
        p = self.out / name
        return p.read_bytes() if p.exists() else None

    def got(self):
        return self._bytes("got0.bin")

    def back(self):
        return self._bytes("back0.bin")

    def image_file(self, name):
        r = subprocess.run(["mcopy", "-n", "-i", "%s@@%d" % (self.image, self.start * 512), "::" + name, "-"],
                           capture_output=True, env=dict(os.environ, MTOOLS_SKIP_CHECK="1"))  # fmt: skip
        return r.stdout if r.returncode == 0 else None

    def partition(self):
        part = self.d / "check.img"
        if not part.exists():
            sh("dd", "if=%s" % self.image, "of=%s" % part, "bs=1M", "skip=%d" % (self.start * 512),
               "iflag=skip_bytes", "conv=sparse", "status=none")  # fmt: skip
        return part

    def fsck_exfat(self):
        return (
            subprocess.run(
                ["fsck.exfat", "-n", str(self.partition())], capture_output=True
            ).returncode
            == 0
        )

    def _exfat(self):
        """The volume through the exFAT image reader of the unit tests."""
        spec = importlib.util.spec_from_file_location("exfat_image", ROOT / "tests/exfat_image.py")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod.ExFat(self.partition())

    def _exfat_entry(self, v, name):
        return next((e for e in v.listdir(None) if e.name.lower() == name.lower()), None)

    def exfat_file(self, name):
        """A root file of the exFAT volume as the image reader sees it, or None."""
        try:
            with self._exfat() as v:
                return self._exfat_entry(v, name)
        except Exception:
            return None

    def exfat_size(self, name):
        try:
            with self._exfat() as v:
                e = self._exfat_entry(v, name)
                return e.size if e else None
        except Exception:
            return None

    def exfat_tail(self, name, n=65536):
        """The last n bytes of a root file, read through its cluster chain."""
        try:
            with self._exfat() as v:
                e = self._exfat_entry(v, name)
                chain = v.chain(e.first, e.size, contiguous=e.contiguous)
                data, want = b"", min(n, e.size)
                for i in range(len(chain) - 1, -1, -1):
                    used = min(v.cluster_size, e.size - i * v.cluster_size)
                    data = v.read_cluster(chain[i])[:used] + data
                    if len(data) >= want:
                        return data[-want:]
        except Exception:
            return None
        return None


def pointer(img):
    """Top left of the red Amiga pointer on a screenshot, None when it is not there."""
    px = img.convert("RGB").load()
    pts = [(x, y) for y in range(img.size[1]) for x in range(img.size[0])
           if px[x, y][0] > 200 and px[x, y][1] < 80 and px[x, y][2] < 80]  # fmt: skip
    return (min(p[0] for p in pts), min(p[1] for p in pts)) if pts else None


def gui(steps, d, env):
    """Drive the Amiga GUI: "click X Y" moves the pointer there with Amiga+cursor keys
    and clicks, "wait S" waits; a screenshot follows each step."""
    from PIL import ImageGrab

    for n, step in enumerate(steps, 1):
        what, *arg = step.split()
        if what == "wait":
            time.sleep(float(arg[0]))
        elif what == "click":
            x, y = int(arg[0]), int(arg[1])
            for _ in range(10):  # the key steps overshoot: repeat until the pointer is there
                cur = pointer(ImageGrab.grab(xdisplay=":%d" % DISPLAY))
                if cur is None or (abs(x - cur[0]) <= 2 and abs(y - cur[1]) <= 2):
                    break
                keys = []
                for delta, pos, neg, fine in (
                    (x - cur[0], "Right", "Left", 1),
                    (y - cur[1], "Down", "Up", 2),
                ):
                    k = pos if delta > 0 else neg
                    keys += ["super+shift+" + k] * (abs(delta) // 40) + ["super+" + k] * (
                        (abs(delta) % 40) // fine
                    )
                subprocess.run(["xdotool", "key", "--delay", "30", *keys], env=env, check=False)
                time.sleep(1)
            for action in ("mousedown", "mouseup"):
                subprocess.run(["xdotool", action, "1"], env=env, check=False)
                time.sleep(0.3)
        ImageGrab.grab(xdisplay=":%d" % DISPLAY).save(d / ("gui%d.png" % n))


def emulate(cfg, d, cfgfile, limit, name, steps=None):
    """Run WinUAE until the guest writes OUT:done or the limit passes. A start
    that dies or shows no sign of the guest by BOOT_LIMIT is tried once more:
    Xvfb now and then fails to come up. Returns (in time, seconds)."""
    out = d / "out"
    # HOME and WINUAE_INI keep the user's WinUAE settings out
    env = dict(os.environ, HOME=str(d / "home"), WINUAE_INI=str(d / "home/winuae.ini"),
               XDG_RUNTIME_DIR=str(d / "xdg"), SDL_VIDEODRIVER="x11", SDL_AUDIODRIVER="dummy")  # fmt: skip
    env.pop("WAYLAND_DISPLAY", None)
    xvfb = ["-n", str(DISPLAY), "-s", "-screen 0 1024x768x24"] if steps else ["-a"]
    for attempt in (1, 2):
        with (d / "winuae.log").open("a") as emu:
            p = subprocess.Popen(["xvfb-run", *xvfb, cfg["winuae"], "-f", str(cfgfile)], env=env, stdout=emu,
                                 stderr=subprocess.STDOUT, start_new_session=True)  # fmt: skip
            t0 = time.monotonic()
            try:
                while (
                    time.monotonic() - t0 < limit
                    and p.poll() is None
                    and not (out / "done").exists()
                ):
                    if time.monotonic() - t0 > BOOT_LIMIT and not (out / "log.txt").exists():
                        break
                    if steps and (out / "gui").exists():  # the guest asks for the gui steps
                        (out / "gui").unlink()
                        gui(steps, d, dict(env, DISPLAY=":%d" % DISPLAY))
                    time.sleep(1)
                took = time.monotonic() - t0
                in_time = (out / "done").exists() and took <= limit
                if in_time:
                    time.sleep(1)  # let the last host write land
            finally:
                stop(p)
        if (out / "log.txt").exists():
            return in_time, took
        if attempt == 1:
            print("  %s: the guest did not start, starting WinUAE again" % name)
    return False, took


def run(cfg, osname, osc, boot, work, name, sc):
    d = work / name
    for sub in ("out", "xdg", "home"):
        (d / sub).mkdir(parents=True)
    out = d / "out"
    payload, up = os.urandom(200000), os.urandom(70000)
    image, start, ml = medium(d, sc, payload, cfg, osc)
    if sc.get("names"):  # long names outside the code page
        fatnames.populate(image, start * 512)
    dev = "MS1:" if sc["medium"] == "floppy" else "FA0:"
    if ml is None:  # the OS mounts it from the RDB
        ml = dict(device=osc.get("ide_device", "scsi.device"), unit=osc.get("ide_unit", 0))
    else:
        ml.setdefault("device", osc.get("ide_device", "scsi.device"))
        ml.setdefault("unit", osc.get("ide_unit", 0))
        mountlist = MOUNTLIST.format(name=dev[:-1], stack=osc.get("stack", 8192), handler=sc.get("handler", "L:fat95"),
                                     control='Control = "%s"\n' % sc["control"] if sc.get("control") else "",
                                     max_transfer=osc.get("max_transfer", 0x20000), **ml)  # fmt: skip
        (out / "mountlist").write_text(mountlist)
    (out / "up.bin").write_bytes(up)
    if sc.get("old_fat95"):  # the fat95 of the last release, for the Installer
        shutil.copyfile(
            old_fat95("68000" if osc.get("tier") == "68000" else "68020"), out / "old_fat95"
        )
    if sc.get("locale"):  # the language files, for install95
        shutil.copytree(ROOT / "dist/locale", out / "locale")
    if cfg.get("debug95") and Path(cfg["debug95"]).exists():
        shutil.copyfile(cfg["debug95"], out / "debug95")
    steps = sc["steps"].format(dev=dev, wait=cfg["wait"], device=ml["device"], unit=ml["unit"],
                               copy=osc.get("copy", "Copy"))  # fmt: skip
    (out / "steps").write_text(steps)
    if sc["medium"] == "floppy":
        floppies = ["nr_floppies=2", "floppy0type=0", "floppy1type=0", "floppy1=%s" % image]
        disk = []
    else:  # a whole disk, no geometry: the guest sees its own RDB or none
        floppies = ["nr_floppies=0", "floppy0type=-1"]
        ctl = os.environ.get("AMIGA_HD_CONTROLLER", "ide0")
        disk = ["hardfile2=rw,DH1:%s,0,0,0,512,0,,%s" % (image, ctl)]
    serial = d / "serial.txt"
    serial.touch()
    rom, ext = os.environ["AMIGA_KICKSTART"], os.environ.get("AMIGA_KICKSTART_EXT")
    if "model" in osc:  # the image keeps each model's ROM as <model>.rom beside it
        rom = str(Path(rom).with_name(osc["model"] + ".rom"))
    model, cpu = osc.get("model", "A1200"), str(osc.get("cpu", "68020"))
    jit = []
    if sc.get("fast"):  # sizes and contents, not timing: 68040 with JIT, not tied to real time
        cpu, jit = "68040", ["cachesize=16384", "warp=true"]
    # the uae units in this order: OUT, a disk on the uae controller, Boot, INST
    lines = (
        ["use_gui=no", "chipset=%s" % ("aga" if model == "A1200" else "ecs"), "chipset_compatible=%s" % model,
         "cpu_model=%s" % cpu, "cpu_24bit_addressing=%s" % ("false" if cpu == "68040" else "true"),
         "cpu_speed=max", "cpu_compatible=false", "chipmem_size=4",
         "fastmem_size=%d" % (osc.get("fast_memory", 8192) // 1024), "kickstart_rom_file=%s" % rom]
        + (["fpu_model=68040", "cycle_exact=false"] if cpu == "68040" else []) + jit  # 68000 and 68020 stay cycle-exact
        + (["kickstart_ext_rom_file=%s" % ext] if ext else [])
        + floppies + ["floppy_speed=800", "joyport1=none", "filesystem2=rw,OUT:OUT:%s,-128" % out]
        + disk + boot + stage_lines(d, sc) + list(osc.get("uae", []))
        + ["unix.serial_port=%s" % serial, ""]
    )  # fmt: skip
    cfgfile = d / "run.uae"
    cfgfile.write_text("\n".join(lines))
    in_time, took = emulate(cfg, d, cfgfile, sc.get("limit", cfg["limit"]), name, sc.get("gui"))
    r = Result(cfg, d, image, start, dev, payload, up)
    checks = [("finished in time", in_time), *sc["checks"](r)]
    print("== %s %s: %s" % (osname, name, sc["doc"]))
    for what, ok in checks:
        print("  %-48s %s" % (what, "ok" if ok else "FAIL"))
    passed = all(ok for _, ok in checks)
    if (out / "debug95.dump").exists():
        state = handler_state(out / "debug95.dump")
        (d / "state.txt").write_text(state)
        if not passed:
            print("".join("    " + line for line in state.splitlines(True)), end="")
    print("  %s in %.0f s, %s" % ("PASS" if passed else "FAIL", took, d))
    return passed


def stage_lines(d, sc):
    """A copy of the release tree as the drive INST:, for the Installer scripts."""
    if not sc.get("stage"):
        return []
    shutil.copytree(STAGE, d / "stage")
    return ["filesystem2=rw,INST:INST:%s,-100" % (d / "stage")]


def handler_state(dump):
    """The parse_debug95.py summary of a dump the guest wrote; never fails the run."""
    try:
        d = parse_debug95.Dump(dump, parse_debug95.Layout(parse_debug95.VARS))
        lines = ["warning: " + w for w in d.warnings()] + parse_debug95.summary_lines(d)
    except (Exception, SystemExit) as e:
        return "no summary of %s: %s\n" % (dump.name, e)
    return "\n".join(lines) + "\n"


def resolve(value):
    """A config path: absolute as given, relative from the repository root."""
    if isinstance(value, list):
        return [resolve(v) for v in value]
    p = Path(value).expanduser()
    return p if p.is_absolute() else ROOT / p


def load_config(path):
    cfg = {
        "winuae": "winuae",
        "wait": 5,
        "limit": 240,
        "work": "build/integration",
    }
    cfg.update(BUILDS)
    cfg.update(yaml.safe_load(path.read_text()) or {})
    if "os" not in cfg:
        sys.exit("%s lacks os" % path)
    for k in PATH_KEYS:
        if k in cfg:
            cfg[k] = resolve(cfg[k])
    return cfg


def shown(p):
    """A path as short as the config wrote it."""
    try:
        return os.path.relpath(p, ROOT) if p.is_relative_to(ROOT.parent) else str(p)
    except ValueError:
        return str(p)


def main():
    sys.stdout.reconfigure(line_buffering=True)  # progress shows up in a log file
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument(
        "--config", type=Path, default=Path(os.environ.get("FAT95_IT_CONFIG", HERE / "config.yaml"))
    )
    ap.add_argument("--os", help="OS profile of the config")
    ap.add_argument(
        "--scenario", action="append", choices=sorted(SCENARIOS), help="run only these (repeatable)"
    )
    ap.add_argument("--list", action="store_true", help="list the scenarios and exit")
    ap.add_argument(
        "--work",
        type=Path,
        help="new directory for the run (default: a new one under the config's work)",
    )
    a = ap.parse_args()
    if a.list:
        for name, s in SCENARIOS.items():
            print("%-15s %-28s %s" % (name, ",".join(s.get("os", ("all",))), s["doc"]))
        return
    cfg = load_config(a.config)
    if a.os not in cfg["os"]:
        sys.exit("--os: one of %s" % ", ".join(cfg["os"]))
    osc = cfg["os"][a.os] or {}
    unset = [v for v in ("AMIGA_SYSTEM", "AMIGA_KICKSTART") if not os.environ.get(v)]
    if unset:
        sys.exit("%s not set: run in an amiga-winuae OS image" % " and ".join(unset))
    if osc.get("tier") == "68000":  # the 68000 builds of fat95 and ptable.library
        for k in ("fat95", "ptable"):
            cfg[k] = Path(str(cfg[k]).replace("/68020/", "/68000/"))
    builds = [
        cfg[k] for k in ("fat95", "dd", "install95", "lsfsres", "ptable") if not cfg[k].exists()
    ]
    builds += [p for p in (SMOKE, NOREQ, NODISK) if not p.exists()]
    if builds:
        sys.exit("missing builds: %s" % ", ".join(map(shown, builds)))
    names = a.scenario or [n for n in SCENARIOS if not SCENARIOS[n].get("request")]
    todo = [n for n in names if a.os in SCENARIOS[n].get("os", (a.os,))]
    if any(SCENARIOS[n].get("stage") for n in todo) and not STAGE.exists():
        sys.exit("missing build: %s (make stage)" % shown(STAGE))
    work = (a.work or cfg["work"] / time.strftime("fat95-it-%Y%m%d-%H%M%S")).resolve()
    if work.exists():
        sys.exit("%s exists; give a new --work directory" % work)
    work.mkdir(parents=True)
    print("%s: %s" % (a.os, " ".join(todo)))
    boot = prepare(cfg, osc, work, any("fsst " in SCENARIOS[n]["steps"] for n in todo))
    failed = [n for n in todo if not run(cfg, a.os, osc, boot, work, n, SCENARIOS[n])]
    print(
        "%s: %d/%d scenarios passed%s"
        % (
            a.os,
            len(todo) - len(failed),
            len(todo),
            "; failed: " + ", ".join(failed) if failed else "",
        )
    )
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
