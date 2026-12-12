"""Replay coverage and collect lint diagnostics on the Java TLC corpus."""
import argparse
from collections import Counter
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from verify_pcal import PLUSCAL_MODELS, strip_pluscal_translation
from verify_tlc import (
    OUT_DIR, UPSTREAM_DIR, find_moon_tla_bin, normalize_moon_verdict, oracle_cases, run_moon_tla,
)


def models(binary, directory):
    for name, tla, cfg, _ in oracle_cases():
        limit = 400_000 if name == "upstream/SimpleRegular" else None
        yield name, tla, cfg, False, limit
    for entry, algorithm in PLUSCAL_MODELS:
        source = UPSTREAM_DIR / entry
        stage = directory / entry
        stage.mkdir()
        for file in source.glob("*.tla"):
            shutil.copyfile(file, stage / file.name)
        raw = stage / f"{algorithm}.tla"
        raw.write_text(strip_pluscal_translation(raw.read_text(encoding="utf-8")), encoding="utf-8")
        if entry != algorithm:
            subprocess.run([binary, "translate", raw, "--out", raw], check=True)
        for cfg in sorted(source.glob("*.cfg")):
            yield f"pluscal/{entry}.{cfg.stem}", stage / f"{entry}.tla", cfg, entry == algorithm, None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--moon-bin", type=lambda path: Path(path).resolve())
    args = parser.parse_args()
    binary = args.moon_bin or find_moon_tla_bin()
    rows = []
    with tempfile.TemporaryDirectory(prefix="moon-diagnostics-") as tmp:
        for name, tla, cfg, pluscal, limit in models(binary, Path(tmp)):
            options = dict(pluscal=pluscal, max_states=limit)
            plain, _ = run_moon_tla(binary, tla, cfg, **options)
            profiled, _ = run_moon_tla(binary, tla, cfg, coverage=True, **options)
            coverage = profiled.pop("coverage")
            plain.pop("coverage", None)
            assert plain == profiled, (name, "coverage changed model-checking output")
            assert sum(action["generated"] for action in coverage["actions"]) == plain["states_generated"], name
            assert sum(action["distinct"] for action in coverage["actions"]) == plain["distinct_states"], name
            mapped = [row for row in coverage["actions"] if "source" in row]
            if pluscal:
                assert mapped, (name, "missing PlusCal label map")
                lines = tla.read_text(encoding="utf-8").splitlines()
                for row in mapped:
                    origin = row["source"]
                    first, last = origin["start_line"], origin["end_line"]
                    assert row["phase"] == "Next" and 1 <= first <= last <= len(lines), (name, row)
                    assert origin["label"] and origin["process"], (name, row)
            else:
                assert not mapped, (name, "unexpected source map on plain TLA+")
            verdict = normalize_moon_verdict(plain)
            if name.startswith(("upstream/", "pluscal/")):
                proc = subprocess.run([
                    binary, "lint", tla, "--cfg", cfg, "--format", "json", "--exit-zero",
                    *(["--pluscal"] if pluscal else []),
                ], capture_output=True, text=True, encoding="utf-8", check=True)
                diagnostics = json.loads(proc.stdout)
                rows.append({"name": name, "verdict": verdict, "diagnostics": diagnostics})
                for diag in diagnostics:
                    print(f"LINT {name} {diag['source']}:{diag['line']}:{diag['column']} "
                          f"{diag['severity']} {diag['code']} {diag['message']}")
            print(f"COVERAGE_OK {name}")
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    (OUT_DIR / "diagnostics-results.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
    normal = [row for row in rows if row["verdict"] == "OK"]
    print(f"Lint: {len(normal)} upstream success cases; "
          f"{sum(bool(row['diagnostics']) for row in normal)} with diagnostics; "
          f"{dict(Counter(d['code'] for row in normal for d in row['diagnostics']))}")
    assert not any(d["severity"] == "error" for row in normal for d in row["diagnostics"])


if __name__ == "__main__":
    main()
