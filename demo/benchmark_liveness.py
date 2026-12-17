"""Serial cold-process liveness matrix against single-worker Java TLC v1.7.4."""
import argparse
import os
from pathlib import Path
from statistics import median
import tempfile

from benchmark import PeakMemoryRunner
from benchmark_matrix import COUNTERS
from verify_tlc import (
    UPSTREAM_DIR, ensure_tlc_jar, find_moon_tla_bin, normalize_moon_verdict,
    run_java_tlc, run_moon_tla,
)

SOURCE = r"""---- MODULE FairComponents ----
EXTENDS Naturals
CONSTANT Groups
VARIABLES group, x
vars == <<group, x>>
Init == group \in 0..(Groups-1) /\ x = 0
Turn == /\ x < 2
        /\ x' = 1 - x
        /\ UNCHANGED group
Finish == x = 0 /\ x' = 2 /\ UNCHANGED group
Next == Turn \/ Finish
Spec == Init /\ [][Next]_vars /\ WF_vars(Turn) /\ SF_vars(Finish)
Terminates == <>(x = 2)
Settles == <>(x = 2 /\ [](x = 2))
====
"""


def workloads(tmp, *, legacy=False):
    flash = UPSTREAM_DIR / "MCFlashWithMutex" / "MCFlashWithMutex.tla"
    yield "FLASH N2D3", flash, flash.with_name("Fair2Nodes3Values.cfg"), (22716, 91680, 21), None
    model = tmp / "FairComponents.tla"
    model.write_text(SOURCE, encoding="utf-8")
    for prop in ("Terminates", "Settles"):
        cfg = tmp / f"{prop}.cfg"
        cfg.write_text(
            f"SPECIFICATION Spec\nCONSTANT Groups = 8000\nPROPERTY {prop}\nCHECK_DEADLOCK FALSE\n",
            encoding="utf-8",
        )
        yield f"FairComponents {prop}", model, cfg, (24000, 32000, 2), None
    if legacy:
        return
    for module, config, counts, witness in (
        ("SimpleAllocator", "LiveC4R2", (2304, 11457, 7), None),
        ("GermanData", "N2D3", (5787, 18633, 19), None),
        ("TokenRing", "N5M5", (3125, 13750, 1), None),
        ("EWD840", "NoMessagesN4", (1566, 15986, 12), None),
        ("MCChangRoberts", "Termination5", (5455, 15113, 21), ("Termination", 6, 6)),
    ):
        tla = UPSTREAM_DIR / module / f"{module}.tla"
        yield f"{module} {config}", tla, tla.with_name(f"{config}.cfg"), counts, witness


def measure(engines, jar, repeats, name, tla, cfg, counts, witness):
    runner = PeakMemoryRunner()
    samples = {label: [] for label, _ in engines}
    order = engines
    for i in range(repeats):
        for label, exe in order:
            context = f"{name} {label} round {i + 1}"
            if exe is None:
                result, _ = run_java_tlc(jar, tla, cfg, runner=runner)
                verdict = result["verdict"]
                expected = "LIVENESS" if witness else "OK"
                loop = result["trace_len"], result["loop_start"]
            else:
                result, _ = run_moon_tla(exe, tla, cfg, runner=runner, graph_nodes=0)
                verdict = normalize_moon_verdict(result)
                expected = f"LIVENESS:{witness[0]}" if witness else "OK"
                trace = result["trace"]
                anchor = result.get("lasso_loop_start")
                loop = len(trace) - int(anchor is not None), anchor
                if witness and (not anchor or not 1 <= anchor < len(trace)
                                or trace[anchor - 1]["state_id"] != trace[-1]["state_id"]):
                    raise AssertionError(f"{context}: unclosed lasso")
            stats = tuple(result[key] for key in COUNTERS)
            # Pin both engines to the same audited reference on every run.
            if verdict != expected or stats != counts or loop != (witness[1:] if witness else (0, None)):
                raise AssertionError(f"{context}: expected {expected} {counts} {witness}, "
                                     f"got {verdict} {stats} {loop}")
            if runner.wall_ms <= 0 or runner.peak_mib <= 0:
                raise AssertionError(f"{context}: invalid wall time or peak RSS")
            samples[label].append((runner.wall_ms, runner.peak_mib))
        order = order[1:] + order[:1]
    return {label: tuple(map(median, zip(*runs))) for label, runs in samples.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline-bin", type=lambda path: Path(path).resolve())
    parser.add_argument("--moon-bin", type=lambda path: Path(path).resolve())
    parser.add_argument("--tlc-jar")
    parser.add_argument("--native-only", action="store_true",
                        help="Compare the original three workloads to --baseline-bin without Java")
    parser.add_argument("--repeats", type=int, default=5)
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be positive")
    if args.native_only and not args.baseline_bin:
        parser.error("--native-only requires --baseline-bin")
    if os.name != "nt" and not hasattr(os, "wait4"):
        parser.error("peak RSS requires Windows or POSIX wait4")
    jar = None if args.native_only else ensure_tlc_jar(args.tlc_jar)
    engines = [("Native", args.moon_bin or find_moon_tla_bin())]
    if args.baseline_bin:
        engines.insert(0, ("Baseline", args.baseline_bin))
    if jar:
        engines.append(("TLC", None))
    ratios = [label for label, _ in engines if label != "Native"]
    columns = ["Workload", "Verdict", "Distinct", "Generated", "Depth"]
    columns += [f"{label} ms / MiB" for label, _ in engines]
    columns += [f"{label} / Native" for label in ratios]
    print(f"Median of {args.repeats} cold processes per cell. Ratios compare wall time.")
    print("| " + " | ".join(columns) + " |")
    print("| --- | --- |" + " ---: |" * (len(columns) - 2))
    with tempfile.TemporaryDirectory(prefix="moon-liveness-") as tmp:
        for case in workloads(Path(tmp), legacy=args.native_only):
            name, _, _, counts, witness = case
            times = measure(engines, jar, args.repeats, *case)
            verdict = f"{witness[0]} {witness[1]}@{witness[2]}" if witness else "OK"
            cells = [name, verdict, *(f"{n:,}" for n in counts)]
            cells += [f"{ms:,.1f} / {rss:,.1f}" for ms, rss in times.values()]
            cells += [f"{times[label][0] / times['Native'][0]:.2f}×" for label in ratios]
            print("| " + " | ".join(cells) + " |", flush=True)


if __name__ == "__main__":
    main()
