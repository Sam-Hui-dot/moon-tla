"""Serial, cold-process safety benchmarks. Report only strictly matched runs."""
import argparse
import os
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory

from benchmark import PeakMemoryRunner, workloads
from verify_tlc import (
    UPSTREAM_DIR, ensure_tlc_jar, find_moon_tla_bin, normalize_moon_verdict,
    run_java_tlc, run_moon_tla,
)

COUNTERS = ("distinct_states", "states_generated", "diameter")


def model(name):
    return UPSTREAM_DIR / name / (name + ".tla")


def matrix(tmp):
    for name, tla, cfg, expected in workloads(tmp):
        if expected[0] >= 1_000_000 or tla.stem == "RaftLogScale":
            yield name, tla, [cfg], expected

    regular = model("SimpleRegular")
    yield "SimpleRegular P7", regular, [regular.with_name("Processes7.cfg")], None
    two = model("TwoPhase")
    cfg = tmp / "SixRM.cfg"
    cfg.write_text("CONSTANT RM = {r1,r2,r3,r4,r5,r6}\nINVARIANT TPTypeOK\n"
                   "SPECIFICATION TPSpec\n", encoding="utf-8")
    yield "TwoPhase RM6", two, [cfg], None

    def pair(label, tla, plain, operator="Symmetry"):
        configs = []
        for mode in ("Plain", "Sym"):
            cfg = tmp / f"{label.split()[-1]}{mode}.cfg"
            cfg.write_text(plain + (f"SYMMETRY {operator}\n" if mode == "Sym" else ""),
                           encoding="utf-8")
            configs.append(cfg)
        return label, tla, configs, None

    allocator = model("SimpleAllocator")
    plain = allocator.with_name("C6R1Plain.cfg").read_text(encoding="utf-8")
    yield pair("SimpleAllocator C6R1", allocator, plain)
    yield pair("SimpleAllocator C6R2", allocator, plain.replace("{r1}", "{r1, r2}"))
    # Safety only. Neither fairness nor a refinement PROPERTY is folded.
    yield pair("GermanControl N3", model("MCGermanControl"),
               "CONSTANTS NODE = {n1,n2,n3} NoNode = noNode Other = other\n"
               "SPECIFICATION Spec\nINVARIANTS TypeOK Coherence\n")
    flash = model("MCFlashWithMutex")
    safety = flash.with_name("Safety2Nodes3Values.cfg").read_text(encoding="utf-8")
    yield pair("FLASH N2D3", flash, safety.replace("SYMMETRY Symmetry\n", ""))
    yield pair("ACP_SB P3", model("ACP_SB_TLC"),
               "CONSTANTS participants = {p0,p1,p2} waiting = waiting notsent = notsent\n"
               "  undecided = undecided commit = commit abort = abort yes = yes no = no\n"
               "SPECIFICATION Spec\nINVARIANT TypeInv\nCHECK_DEADLOCK FALSE\n", "Perms")


def measure(binary, jar, repeats, name, tla, configs, expected):
    runner = PeakMemoryRunner()
    # One new child per cell. Cycle the starting position across all variants.
    order = [(mode, engine) for mode in range(len(configs)) for engine in ("native", "TLC")]
    samples = {key: [] for key in order}
    counts = {0: expected} if expected is not None else {}
    for i in range(repeats):
        for mode, engine in order:
            cfg = configs[mode]
            if engine == "native":
                result, _ = run_moon_tla(
                    binary, tla, cfg, runner=runner, graph_nodes=0, max_states=1_000_000,
                )
                verdict = normalize_moon_verdict(result)
                if result["symmetry_applied"] != bool(mode):
                    raise AssertionError(f"{name}: unexpected symmetry mode for {cfg}")
            else:
                result, _ = run_java_tlc(jar, tla, cfg, runner=runner)
                verdict = result["verdict"]
            stats = tuple(result[k] for k in COUNTERS)
            reference = counts.setdefault(mode, stats)
            if verdict != "OK" or stats != reference or min(stats) <= 0 or runner.peak_mib <= 0:
                raise AssertionError(f"{name} {cfg.name} {engine} round {i+1}: "
                                     f"expected OK {reference}, got {verdict} {stats}, "
                                     f"RSS {runner.peak_mib}")
            samples[mode, engine].append((runner.wall_ms, runner.peak_mib))
        order = order[1:] + order[:1]

    if len(configs) == 2 and (counts[1][0] >= counts[0][0] or counts[0][2] != counts[1][2]):
        raise AssertionError(f"{name}: expected fewer states at equal depth, got {counts}")
    for mode, (distinct, generated, depth) in counts.items():
        ratio = f"{counts[0][0] / distinct:.2f}x" if mode else "-"
        label = ("on" if mode else "off") if len(configs) == 2 else "-"
        cells = []
        for engine in ("native", "TLC"):
            ms, rss = map(median, zip(*samples[mode, engine]))
            cells.append(f"{ms:,.1f} / {rss:,.1f}")
        print(f"| {name} | {label} | {distinct:,} | {generated:,} | {depth} | "
              f"{ratio} | {cells[0]} | {cells[1]} |", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repeats", type=int, default=5)
    parser.add_argument("--tlc-jar")
    args = parser.parse_args()
    if args.repeats < 2:
        parser.error("at least two rounds are required")
    if os.name != "nt" and not hasattr(os, "wait4"):
        parser.error("peak RSS requires Windows or POSIX wait4")
    binary = find_moon_tla_bin()
    jar = ensure_tlc_jar(args.tlc_jar)
    print(f"Median of {args.repeats} independent processes per cell. Only OK rows are printed.")
    print("| Workload | SYMMETRY | Distinct | Generated | Depth | Reduction | "
          "Native ms / MiB | TLC ms / MiB |")
    print("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |")
    with TemporaryDirectory(prefix="moon-matrix-") as tmp:
        for case in matrix(Path(tmp)):
            measure(binary, jar, args.repeats, *case)


if __name__ == "__main__":
    main()
