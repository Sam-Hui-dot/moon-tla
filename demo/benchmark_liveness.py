"""Benchmark ordinary and generalized Büchi liveness against a native baseline."""
import argparse
from pathlib import Path
from statistics import median
import tempfile

from verify_tlc import UPSTREAM_DIR, find_moon_tla_bin, normalize_moon_verdict, run_moon_tla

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


def workloads(tmp):
    model = UPSTREAM_DIR / "MCFlashWithMutex" / "MCFlashWithMutex.tla"
    yield "FlashProtocol, 2 nodes / 3 data values", model, model.with_name("Fair2Nodes3Values.cfg"), (22716, 91680, 21)
    model = tmp / "FairComponents.tla"
    model.write_text(SOURCE, encoding="utf-8")
    for title, prop in [("Fair SCC", "Terminates"), ("GBA product", "Settles")]:
        cfg = tmp / f"{prop}.cfg"
        cfg.write_text(
            f"SPECIFICATION Spec\nCONSTANT Groups = 8000\nPROPERTY {prop}\nCHECK_DEADLOCK FALSE\n",
            encoding="utf-8",
        )
        yield f"{title}, 8,000 independent groups", model, cfg, (24_000, 32_000, 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline-bin", required=True, type=lambda path: Path(path).resolve())
    parser.add_argument("--moon-bin", type=lambda path: Path(path).resolve())
    parser.add_argument("--repeats", type=int, default=5)
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be positive")
    binary = args.moon_bin or find_moon_tla_bin()
    print("| Workload | Distinct | Generated | Depth | Baseline | Current | Speedup |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | ---: |")
    with tempfile.TemporaryDirectory(prefix="moon-liveness-") as tmp:
        for name, tla, cfg, expected in workloads(Path(tmp)):
            samples = [[], []]
            for repeat in range(args.repeats):
                for i in (0, 1) if repeat % 2 == 0 else (1, 0):
                    exe = (args.baseline_bin, binary)[i]
                    result, ms = run_moon_tla(exe, tla, cfg, graph_nodes=0)
                    counts = tuple(result[key] for key in ("distinct_states", "states_generated", "diameter"))
                    assert normalize_moon_verdict(result) == "OK" and counts == expected, (name, exe, result)
                    samples[i].append(ms)
            before, after = map(median, samples)
            distinct, generated, depth = expected
            print(f"| {name} | {distinct:,} | {generated:,} | {depth} | "
                  f"{before:,.1f} ms | {after:,.1f} ms | {before/after:.2f}× |", flush=True)


if __name__ == "__main__":
    main()
