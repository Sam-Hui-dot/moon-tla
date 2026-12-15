"""Time the same six-client allocator with and without symmetry in both checkers."""
import argparse
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory

from verify_tlc import (
    UPSTREAM_DIR, ensure_tlc_jar, find_moon_tla_bin, normalize_moon_verdict,
    run_java_tlc, run_moon_tla,
)


def benchmark(binary, jar, repeats, work, resources):
    model = UPSTREAM_DIR / "SimpleAllocator" / "SimpleAllocator.tla"
    configs = []
    for mode in ("Plain", "Sym"):
        original = model.with_name(f"C6R1{mode}.cfg").read_text(encoding="utf-8")
        cfg = work / f"C6R{resources}{mode}.cfg"
        if resources == 2:
            original = original.replace("Resources = {r1}", "Resources = {r1, r2}")
        cfg.write_text(original, encoding="utf-8")
        configs.append(cfg)
    plain, sym = [cfg.read_text(encoding="utf-8") for cfg in configs]
    assert sym == plain + "SYMMETRY Symmetry\n"
    samples = [([], []), ([], [])]
    counts = [None, None]
    for i in range(repeats):
        for mode in (0, 1) if i % 2 == 0 else (1, 0):
            cfg = configs[mode]
            moon, ms = run_moon_tla(binary, model, cfg, graph_nodes=0)
            tlc, js = run_java_tlc(jar, model, cfg)
            assert moon["symmetry_applied"] == bool(mode)
            assert normalize_moon_verdict(moon) == tlc["verdict"] == "OK"
            keys = ("distinct_states", "states_generated", "diameter")
            stats = tuple(moon[key] for key in keys)
            assert stats == tuple(tlc[key] for key in keys), (cfg.name, stats, tlc)
            assert counts[mode] in (None, stats)
            counts[mode] = stats
            samples[mode][0].append(ms)
            samples[mode][1].append(js)
    assert counts[0][0] > counts[1][0] and counts[0][2] == counts[1][2]
    for cfg, stats, times in zip(configs, counts, samples):
        native, java = map(median, times)
        print(f"{cfg.stem} OK {stats} native={native:.1f} ms TLC={java:.1f} ms", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repeats", type=int, default=5)
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be positive")
    binary = find_moon_tla_bin()
    jar = ensure_tlc_jar(None)
    with TemporaryDirectory(prefix="moon-symmetry-") as tmp:
        for resources in (1, 2):
            benchmark(binary, jar, args.repeats, Path(tmp), resources)


if __name__ == "__main__":
    main()
