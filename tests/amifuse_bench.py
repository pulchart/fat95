"""CPU cycles and device requests per file operation, the built handler against a baseline release, on emulated 68000 and 68020.

Status: handler-in-the-loop tier, by hand. Cycles are Musashi counts of the handler code with exec and the device emulated outside the CPU, so they leave out caches, Chip RAM wait states and disk time; the 68080 tier is not emulated.
Run: python3 tests/amifuse_bench.py [--baseline REF]"""

import argparse
import json
import os
from pathlib import Path
import random
import re
import subprocess
import sys
import tempfile
from types import SimpleNamespace
from toolchain import ROOT, RUNS

PROFILES = ["fat12_1440", "fat16_32m", "fat32_128m", "exfat_128m"]
CPUS = ["68000", "68020"]
OPERATIONS = [
    ("mount", "start the handler on the volume"),
    ("mkdir", "create a directory"),
    ("create short", "create files with 8.3 names, 512 bytes each"),
    ("create long", "create files with long names, 512 bytes each"),
    ("list", "list the directory"),
    ("lookup", "examine every file by name"),
    ("write big", "write a 512 KByte file"),
    ("read big", "read it in 32 KByte requests"),
    ("read random", "read 4 KBytes at random offsets"),
    ("rename", "rename files with long names"),
    ("delete", "delete every file"),
]
FILES = 48
BIG = 512 * 1024


def payload(size, seed):
    return random.Random(seed).randbytes(size)


def version(driver):
    """The version in the $VER of a handler binary."""
    m = re.search(rb"\$VER: fat95 (\S+)", Path(driver).read_bytes())
    return m.group(1).decode() if m else "?"


# - - worker: one profile, one CPU, one binary - - - - - - - - - - - - -


def worker(profile, cpu, driver, folder):
    import amifuse.vamos_runner as runner
    from amitools.vamos.machine.machine import Machine
    from amitools.vamos.schedule import RunResult
    import amifuse_io_ab as ab  # holds timer requests, so flushes happen where asked
    from amifuse_bridge import okay
    from amifuse_images import create_image
    import exfat_image as ex

    cycles = [0]
    execute = Machine.execute

    def counted(self, max_cycles=1000):
        result = execute(self, max_cycles)
        cycles[0] += result.cycles
        return result

    Machine.execute = counted
    # A slice adds its cycles when it ends, and the handler waits for the next
    # packet inside one, so a slice can spill into the next operation; a short
    # slice keeps that error small.
    runner.VamosHandlerRuntime.SLICE_CYCLES = 1000
    setup = runner.VamosHandlerRuntime.setup
    runner.VamosHandlerRuntime.setup = lambda self, **kw: setup(
        self, cpu=cpu, debug=kw.get("debug", False)
    )

    image = folder / "disk.img"
    if profile.startswith("exfat"):
        ex.mkfs(image, 128 * 1024 * 1024, "BENCH").close()
        volume = SimpleNamespace(total_sectors=image.stat().st_size // 512, fat_bits=0)
        kwargs = dict(volume=volume, startup="+e")
    else:
        create_image(image, profile)
        kwargs = {}

    def settle():
        """Let the handler finish what it does after a reply, so its cycles count where they belong."""
        while b.launcher.run(max_cycles=1_000_000) == RunResult.BUSY:
            pass

    results = {}
    ab._hold_timer = True
    start = cycles[0]
    b = ab.MeasuredBridge(image, driver, **kwargs)
    settle()
    results["mount"] = dict(cycles=cycles[0] - start, read=0, write=0)

    def measure(name, fn):
        b.reset_counts()
        start = cycles[0]
        fn()
        b.flush_volume()
        settle()
        m = b.metrics
        results[name] = dict(cycles=cycles[0] - start, read=m["read"], write=m["write"])

    short = [f"F{n:03}.DAT" for n in range(FILES)]
    long = [f"Long file name number {n:03} for the benchmark.txt" for n in range(FILES)]
    rng = random.Random(95)
    try:
        measure("mkdir", lambda: b.free_lock(okay(b.create_dir(0, "bench"))))
        measure(
            "create short",
            lambda: [b.put("/bench/" + n, payload(512, i)) for i, n in enumerate(short)],
        )
        measure(
            "create long",
            lambda: [b.put("/bench/" + n, payload(512, i)) for i, n in enumerate(long)],
        )
        measure("list", lambda: b.list_dir_path("/bench"))
        measure(
            "lookup",
            lambda: [okay((b.stat_path("/bench/" + n) is not None,)) for n in short + long],
        )
        measure("write big", lambda: b.put("/bench/big.bin", payload(BIG, 1)))

        def read_big():
            for offset in range(0, BIG, 32768):
                assert (
                    b.read_file("/bench/big.bin", 32768, offset)
                    == payload(BIG, 1)[offset : offset + 32768]
                )

        def read_random():
            handle, lock = b.open_file("/bench/big.bin", os.O_RDONLY)
            try:
                for _ in range(32):
                    assert len(b.read_handle_at(handle, rng.randrange(0, BIG - 4096), 4096)) == 4096
            finally:
                b.close_file(handle)
                if lock:
                    b.free_lock(lock)

        measure("read big", read_big)
        measure("read random", read_random)
        measure(
            "rename",
            lambda: [okay(b.rename_object(0, "bench/" + n, 0, "bench/R" + n)) for n in long],
        )
        measure(
            "delete",
            lambda: [
                okay(b.delete_object(0, "bench/" + n))
                for n in short + ["R" + n for n in long] + ["big.bin"]
            ],
        )
    finally:
        ab._hold_timer = False
        b.shutdown_handler()
        b.close()
    return results


# - - driver: build the baseline, run every worker, print the table  - -


def baseline_tree(ref):
    """A built tree of ref: an existing directory, or a git worktree under the runs folder."""
    if Path(ref).is_dir():
        return Path(ref)
    sha = subprocess.run(
        ["git", "-C", str(ROOT), "rev-parse", "--short", ref + "^{commit}"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip()
    tree = RUNS / f"baseline-{sha}"
    if not tree.exists():
        RUNS.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["git", "-C", str(ROOT), "worktree", "add", "--detach", str(tree), sha], check=True
        )
    if not all((tree / f"dist/l/{cpu}/fat95").exists() for cpu in CPUS):
        subprocess.run(["make", "-C", str(tree), "fat95-000", "fat95-020"], check=True)
    return tree


def latest_release():
    tags = subprocess.run(
        ["git", "-C", str(ROOT), "tag", "--list", "v[0-9]*", "--sort=-creatordate"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.split()
    return next(t for t in tags if not t.endswith("-dev"))


def change(old, new):
    if not old:
        return ""
    return f"{(new - old) * 100 / old:+.1f} %"


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--baseline", help="git ref or built tree (default: the newest release tag)")
    ap.add_argument("--profile", action="append", choices=PROFILES)
    ap.add_argument("--cpu", action="append", choices=CPUS)
    args = ap.parse_args()
    ref = args.baseline or latest_release()
    trees = {"baseline": baseline_tree(ref), "current": ROOT}
    for tree in trees.values():
        for cpu in CPUS:
            if not (tree / f"dist/l/{cpu}/fat95").exists():
                raise SystemExit(f"{tree}/dist/l/{cpu}/fat95 is missing: run make fat95 there")
    names = {k: version(t / "dist/l/68020/fat95") for k, t in trees.items()}
    RUNS.mkdir(parents=True, exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix="bench-", dir=RUNS)).resolve()
    results = []
    for profile in args.profile or PROFILES:
        for cpu in args.cpu or CPUS:
            for which, tree in trees.items():
                if (
                    which == "baseline"
                    and profile.startswith("exfat")
                    and int(names[which].split(".")[0]) < 6
                ):
                    continue  # releases before 6.0 do not mount exFAT
                folder = out / f"{profile}-{cpu}-{which}"
                folder.mkdir()
                driver = tree / f"dist/l/{cpu}/fat95"
                with (folder / "run.log").open("w") as log:
                    subprocess.run(
                        [
                            sys.executable,
                            __file__,
                            "--worker",
                            profile,
                            cpu,
                            str(driver),
                            str(folder),
                        ],
                        stdout=log,
                        stderr=subprocess.STDOUT,
                        timeout=1800,
                        check=True,
                    )
                data = json.loads((folder / "result.json").read_text())
                results.append(dict(profile=profile, cpu=cpu, which=which, ops=data))
                print(f"{profile} {cpu} {which}: done", flush=True)
    (out / "summary.json").write_text(
        json.dumps(dict(versions=names, results=results), indent=2) + "\n"
    )

    def get(profile, cpu, which):
        return next(
            (
                r["ops"]
                for r in results
                if r["profile"] == profile and r["cpu"] == cpu and r["which"] == which
            ),
            None,
        )

    old, new = names["baseline"], names["current"]
    lines = [
        f"fat95 {old} (baseline {ref}) against fat95 {new}, Musashi cycles and device requests per operation.",
        "",
        f"| volume | operation | CPU | cycles {old} | cycles {new} | change | reads/writes {old} | reads/writes {new} |",
        "|---|---|---|---:|---:|---:|---:|---:|",
    ]
    for profile in args.profile or PROFILES:
        for op, _ in OPERATIONS:
            for cpu in args.cpu or CPUS:
                a, b = get(profile, cpu, "baseline"), get(profile, cpu, "current")
                if not b or op not in b:
                    continue
                oa = a[op] if a else None
                ob = b[op]
                lines.append(
                    f"| {profile} | {op} | {cpu} | {oa['cycles'] if oa else ''} | {ob['cycles']} | "
                    f"{change(oa and oa['cycles'], ob['cycles'])} | "
                    f"{(oa and str(oa['read']) + '/' + str(oa['write'])) or ''} | {ob['read']}/{ob['write']} |"
                )
    lines += ["", "Operations:", ""] + [f"- {op}: {what}" for op, what in OPERATIONS]
    (out / "summary.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    print(out)


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--worker":
        profile, cpu, driver, folder = sys.argv[2:]
        folder = Path(folder)
        result = worker(profile, cpu, Path(driver), folder)
        (folder / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    else:
        main()
