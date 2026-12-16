import argparse
import os
import shutil
import statistics
import subprocess
import tempfile
import time
from pathlib import Path

from verify_tlc import (
    SPECS_DIR,
    ensure_tlc_jar,
    find_moon_tla_bin,
    normalize_moon_verdict,
    run_java_tlc,
    run_moon_tla,
)

GRID = r"""---- MODULE Grid ----
EXTENDS Naturals
CONSTANTS Width, Height
VARIABLES x, y
Init == x = 0 /\ y = 0
Next == \/ /\ x' = (x + 1) % Width
           /\ UNCHANGED y
        \/ /\ y' = (y + 1) % Height
           /\ UNCHANGED x
TypeOK == x \in 0..(Width - 1) /\ y \in 0..(Height - 1)
====
"""
MIB = 1024 * 1024


def windows_wait_for_peak(proc):
    import ctypes
    from ctypes import wintypes

    class Counters(ctypes.Structure):
        _fields_ = [
            ("size", wintypes.DWORD),
            ("page_faults", wintypes.DWORD),
            ("peak_working_set", ctypes.c_size_t),
            ("working_set", ctypes.c_size_t),
            ("peak_paged_pool", ctypes.c_size_t),
            ("paged_pool", ctypes.c_size_t),
            ("peak_nonpaged_pool", ctypes.c_size_t),
            ("nonpaged_pool", ctypes.c_size_t),
            ("pagefile", ctypes.c_size_t),
            ("peak_pagefile", ctypes.c_size_t),
        ]

    info = ctypes.WinDLL("kernel32", use_last_error=True).K32GetProcessMemoryInfo
    info.argtypes = (wintypes.HANDLE, ctypes.POINTER(Counters), wintypes.DWORD)
    info.restype = wintypes.BOOL
    counters = Counters()
    counters.size = ctypes.sizeof(counters)
    peak = 0
    while True:
        # CPython's Popen retains the process handle until it is collected.
        if info(int(proc._handle), ctypes.byref(counters), counters.size):
            peak = max(peak, counters.peak_working_set)
        if proc.poll() is not None:
            break
        try:
            proc.wait(timeout=0.005)
        except subprocess.TimeoutExpired:
            pass
    if not peak:
        raise RuntimeError("Unable to read the child process's peak working set")
    return peak


class PeakMemoryRunner:
    def __init__(self):
        self.peak_mib = 0.0
        self.wall_ms = 0.0

    def __call__(self, cmd, *, cwd, capture_output, text, encoding, check=False):
        # File-backed output lets wait4 collect the exact child's usage without
        # pipe backpressure or a cumulative RUSAGE_CHILDREN high-water mark.
        assert capture_output and text
        with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
            start = time.perf_counter()
            with subprocess.Popen(cmd, cwd=cwd, stdout=out, stderr=err) as proc:
                if os.name == "nt":
                    peak = windows_wait_for_peak(proc)
                else:
                    _, status, usage = os.wait4(proc.pid, 0)
                    proc.returncode = os.waitstatus_to_exitcode(status)
                    peak = usage.ru_maxrss * (1 if os.uname().sysname == "Darwin" else 1024)
                self.wall_ms = (time.perf_counter() - start) * 1000
                self.peak_mib = peak / MIB
                out.seek(0)
                err.seek(0)
                result = subprocess.CompletedProcess(
                    cmd, proc.returncode, out.read().decode(encoding), err.read().decode(encoding)
                )
                if check:
                    result.check_returncode()
                return result


def workloads(directory):
    for width, height in [(100, 100), (200, 250), (400, 250), (1000, 500), (1000, 1000)]:
        case_dir = directory / f"{width}x{height}"
        case_dir.mkdir()
        tla = case_dir / "Grid.tla"
        cfg = tla.with_suffix(".cfg")
        tla.write_text(GRID, encoding="utf-8")
        cfg.write_text(
            f"INIT Init\nNEXT Next\nCONSTANTS Width = {width} Height = {height}\nINVARIANT TypeOK\n",
            encoding="utf-8",
        )
        count = width * height
        yield f"Grid {width}x{height}", tla, cfg, (count, 1 + 2 * count, width + height - 1)

    tla = SPECS_DIR / "RaftLogScale.tla"
    yield "RaftLogScale", tla, tla.with_suffix(".cfg"), (29923, 143953, 22)

    raft = directory / "raft-large"
    raft.mkdir()
    shutil.copyfile(tla, raft / tla.name)
    cfg = raft / "RaftLogScale.cfg"
    cfg.write_text(
        tla.with_suffix(".cfg").read_text(encoding="utf-8")
        .replace("MaxTerm = 3", "MaxTerm = 4")
        .replace("MaxLog = 3", "MaxLog = 5"),
        encoding="utf-8",
    )
    yield "RaftLogScale (4 terms, 5 entries)", raft / tla.name, cfg, (337069, 1950310, 32)


def main():
    parser = argparse.ArgumentParser(description="Benchmark native moon-tla against Java TLC v1.7.4")
    parser.add_argument("--repeats", type=int, default=5)
    parser.add_argument("--tlc-jar")
    parser.add_argument("--native-only", action="store_true",
                        help="Skip Java and alternate native execution order each round")
    parser.add_argument("--moon-bin", type=lambda path: Path(path).resolve(), help="Use an existing native release binary")
    parser.add_argument("--baseline-bin", type=lambda path: Path(path).resolve(), help="Also measure a prior native release binary")
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be at least 1")
    if os.name != "nt" and not hasattr(os, "wait4"):
        parser.error("peak RSS measurement requires Windows or POSIX wait4")
    jar = None if args.native_only else ensure_tlc_jar(args.tlc_jar)
    moon = args.moon_bin or find_moon_tla_bin()
    engines = [("moon-tla", moon)]
    if not args.native_only:
        engines.append(("Java TLC", None))
    if args.baseline_bin:
        engines.insert(0, ("prior moon-tla", args.baseline_bin))

    print("| Workload | Engine | Distinct | Generated | Diameter | Wall time | Generated/s | Peak RSS |")
    print("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |")
    runner = PeakMemoryRunner()
    with tempfile.TemporaryDirectory(prefix="moon_tla_bench_") as tmp:
        for name, tla, cfg, expected in workloads(Path(tmp)):
            samples = {engine: [] for engine, _ in engines}
            for repeat in range(args.repeats):
                order = reversed(engines) if args.native_only and repeat % 2 else engines
                for engine, binary in order:
                    if binary is None:
                        result, ms = run_java_tlc(jar, tla, cfg, runner=runner)
                        verdict = result["verdict"]
                    else:
                        result, ms = run_moon_tla(
                            binary, tla, cfg, runner=runner, graph_nodes=0, max_states=expected[0],
                        )
                        verdict = normalize_moon_verdict(result)
                    counters = tuple(result[k] for k in ("distinct_states", "states_generated", "diameter"))
                    if verdict != "OK" or counters != expected:
                        raise AssertionError(f"{name} {engine}: expected OK {expected}, got {verdict} {counters}")
                    samples[engine].append((ms, runner.peak_mib))
            for engine, _ in engines:
                ms = statistics.median(sample[0] for sample in samples[engine])
                rss = statistics.median(sample[1] for sample in samples[engine])
                count, generated, depth = expected
                print(
                    f"| {name} | {engine} | {count:,} | {generated:,} | {depth} | "
                    f"{ms:,.1f} ms | {generated * 1000 / ms:,.0f} | {rss:.1f} MiB |",
                    flush=True,
                )


if __name__ == "__main__":
    main()
