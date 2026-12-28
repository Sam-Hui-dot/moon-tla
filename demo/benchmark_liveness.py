"""Serial cold-process liveness matrix against one or more worker counts for Java TLC v1.7.4."""
import argparse
import json
import math
import os
import platform
import re
from pathlib import Path
from statistics import median
import tempfile

from verification_evidence import digest, environment
from oracle_manifest import T20, T21, industrial_cases, state_limit
from benchmark import PeakMemoryRunner
from benchmark_matrix import COUNTERS
from verify_tlc import (
    OUT_DIR, UPSTREAM_DIR, ensure_tlc_jar, find_moon_tla_bin, normalize_moon_verdict,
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


def workloads(tmp, *, legacy=False, extended=False):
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

    if extended:
        for module, config in (("APspanning", "APspanning"),
                               ("EnvironmentController", "Immediate")):
            tla = UPSTREAM_DIR / module / f"{module}.tla"
            case = f"upstream/{module}" + (f".{config}" if config != module else "")
            yield case, tla, tla.with_name(f"{config}.cfg"), T20[case][1:4], None


def industrial_workloads():
    selected = {"IndexSmoke", "ResolvedTS", "KafkaPair", "KafkaOffload", "CosmosEventual", "LedgerChaining"}
    for name, tla, cfg, _ in industrial_cases():
        if name.split("/")[1] in selected:
            yield name, tla, cfg, T21[name][1:4], None


def worker_list(value):
    workers = value.split(",")
    if (len(set(workers)) != len(workers)
            or any(not re.fullmatch(r"auto|[1-9][0-9]*", w) for w in workers)):
        raise argparse.ArgumentTypeError("expected distinct positive counts or auto, e.g. 1,4")
    return workers


def benchmark_counts_match(actual, reference, *, parallel_industrial):
    # Parallel TLC can discover a longer path first. The one-worker oracle
    # and all existing workloads always require the exact reference depth.
    return (tuple(actual) == tuple(reference) or
            (parallel_industrial and tuple(actual[:2]) == tuple(reference[:2])
             and reference[2] < actual[2] <= reference[0]))


def measure(engines, jar, repeats, name, tla, cfg, counts, witness, *, workers=None, log=None):
    runner = PeakMemoryRunner()
    samples = {label: [] for label, _ in engines}
    order = engines
    for i in range(repeats):
        for label, exe in order:
            context = f"{name} {label} round {i + 1}"
            if exe is None:
                if workers is None:
                    result, _ = run_java_tlc(jar, tla, cfg, runner=runner)
                else:
                    requested = workers[label]
                    result, _ = run_java_tlc(jar, tla, cfg, runner=runner, workers=requested)
                    report = re.search(r"with (\d+) workers? on ", result["raw"])
                    if not report or (requested != "auto" and report[1] != requested):
                        raise AssertionError(f"{context}: worker count not confirmed by TLC")
                verdict = result["verdict"]
                expected = "LIVENESS" if witness else "OK"
                loop = result["trace_len"], result["loop_start"]
            else:
                limit = state_limit(name)
                result, _ = run_moon_tla(exe, tla, cfg, runner=runner, graph_nodes=0,
                                         **({"max_states": limit} if limit else {}))
                verdict = normalize_moon_verdict(result)
                expected = f"LIVENESS:{witness[0]}" if witness else "OK"
                trace = result["trace"]
                anchor = result.get("lasso_loop_start")
                loop = len(trace) - int(anchor is not None), anchor
                if witness and (not anchor or not 1 <= anchor < len(trace)
                                or trace[anchor - 1]["state_id"] != trace[-1]["state_id"]):
                    raise AssertionError(f"{context}: unclosed lasso")
            stats = tuple(result[key] for key in COUNTERS)
            parallel = name in T21 and label == "TLC-4" and exe is None and workers and workers[label] == "4"
            if (verdict != expected or not benchmark_counts_match(stats, counts, parallel_industrial=parallel)
                    or loop != (witness[1:] if witness else (0, None))):
                raise AssertionError(f"{context}: expected {expected} {counts} {witness}, "
                                     f"got {verdict} {stats} {loop}")
            if stats != counts:
                print(f"{context}: parallel depth {stats[2]}, one-worker depth {counts[2]}", flush=True)
            if not all(math.isfinite(v) and v > 0 for v in (runner.wall_ms, runner.peak_mib)):
                raise AssertionError(f"{context}: invalid wall time or peak RSS")
            samples[label].append((runner.wall_ms, runner.peak_mib))
            if log is not None:
                log.append({"engine": label, "round": i + 1,
                            "workers": int(report[1]) if exe is None and workers else 1,
                            "verdict": verdict, "counts": stats, "witness": loop,
                            "ms": runner.wall_ms, "peak_mib": runner.peak_mib})
        order = order[1:] + order[:1]
    return {label: tuple(map(median, zip(*runs))) for label, runs in samples.items()}


def processor_name():
    if os.name == "nt":
        import winreg
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,
                            r"HARDWARE\DESCRIPTION\System\CentralProcessor\0") as key:
            return winreg.QueryValueEx(key, "ProcessorNameString")[0].strip()
    return platform.processor() or platform.machine()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline-bin", type=lambda path: Path(path).resolve())
    parser.add_argument("--moon-bin", type=lambda path: Path(path).resolve())
    parser.add_argument("--tlc-jar")
    parser.add_argument("--native-only", action="store_true",
                        help="Compare the original three workloads to --baseline-bin without Java")
    parser.add_argument("--repeats", type=int, default=5)
    parser.add_argument("--tlc-workers", type=worker_list, default="1", metavar="1,4")
    parser.add_argument("--industrial", action="store_true", help="run the T21 industrial matrix")
    parser.add_argument("--extended", action="store_true", help="include T20 protocols")
    parser.add_argument("--save-results", dest="json_out", action="store_const",
                        const=OUT_DIR / "liveness.json", help="save demo/out/liveness.json")
    args = parser.parse_args()
    if args.industrial:
        if args.extended or args.baseline_bin or args.native_only:
            parser.error("--industrial is a separate Native/TLC matrix")
        if args.json_out:
            args.json_out = OUT_DIR / "industrial-bench.json"
    if args.native_only and (args.extended or args.json_out or args.tlc_workers != ["1"]):
        parser.error("extended, worker and evidence options require Java")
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
    workers = {f"TLC-{w}": w for w in args.tlc_workers}
    if jar:
        engines.extend((label, None) for label in workers)
    records = {}
    if args.json_out:
        start = environment(dict(engines)["Native"], jar)
        baseline = digest(args.baseline_bin) if args.baseline_bin else None
        args.json_out.unlink(missing_ok=True)
    ratios = [label for label, _ in engines if label != "Native"]
    columns = ["Workload", "Verdict", "Distinct", "Generated", "Oracle depth"]
    columns += [f"{label} ms / MiB" for label, _ in engines]
    columns += [f"{label} / Native" for label in ratios]
    print(f"Median of {args.repeats} cold processes per cell. Ratios compare wall time.")
    print("| " + " | ".join(columns) + " |")
    print("| --- | --- |" + " ---: |" * (len(columns) - 2))
    with tempfile.TemporaryDirectory(prefix="moon-liveness-") as tmp:
        matrix = (industrial_workloads() if args.industrial else
                  workloads(Path(tmp), legacy=args.native_only, extended=args.extended))
        for case in matrix:
            name, _, _, counts, witness = case
            # Baselines may predate the evaluator support needed by the new models.
            active = [(k, v) for k, v in engines if k != "Baseline" or name not in T20]
            records[name] = []
            times = measure(active, jar, args.repeats, *case, workers=workers, log=records[name])
            verdict = f"{witness[0]} {witness[1]}@{witness[2]}" if witness else "OK"
            cells = [name, verdict, *(f"{n:,}" for n in counts)]
            cells += [f"{times[k][0]:,.1f} / {times[k][1]:,.1f}" if k in times else "—"
                      for k, _ in engines]
            cells += [f"{times[label][0] / times['Native'][0]:.2f}×" if label in times else "—"
                      for label in ratios]
            print("| " + " | ".join(cells) + " |", flush=True)

    if args.json_out:
        if (environment(dict(engines)["Native"], jar) != start
                or (args.baseline_bin and baseline != digest(args.baseline_bin))):
            raise RuntimeError("benchmark inputs changed during measurement")
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps({
            "environment": start, "benchmark_sha256": digest(Path(__file__)),
            "runner_sha256": digest(Path(__file__).with_name("benchmark.py")),
            "platform": platform.platform(), "processor": processor_name(),
            "logical_cpus": os.cpu_count(), "repeats": args.repeats,
            "baseline_sha256": baseline,
            "samples": records,
        }, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
