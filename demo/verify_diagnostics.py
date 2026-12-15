"""Replay coverage and collect lint diagnostics on the Java TLC corpus."""
import argparse
from collections import Counter
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from verify_pcal import pluscal_cases, strip_pluscal_translation
from verify_tlc import (
    OUT_DIR, UPSTREAM_DIR, find_moon_tla_bin, normalize_moon_verdict, oracle_cases, run_moon_tla,
)


def models(binary, directory):
    for name, tla, cfg, _ in oracle_cases():
        limit = 400_000 if name == "upstream/SimpleRegular" else None
        yield name, tla, cfg, False, limit
    for entry, algorithm, configs in pluscal_cases(UPSTREAM_DIR):
        source = UPSTREAM_DIR / entry
        stage = directory / entry
        stage.mkdir()
        for file in source.glob("*.tla"):
            shutil.copyfile(file, stage / file.name)
        raw = stage / f"{algorithm}.tla"
        raw.write_text(strip_pluscal_translation(raw.read_text(encoding="utf-8")), encoding="utf-8")
        if entry != algorithm:
            subprocess.run([binary, "translate", raw, "--out", raw], check=True)
        for cfg in configs:
            yield f"pluscal/{entry}.{cfg.stem}", stage / f"{entry}.tla", cfg, entry == algorithm, None


def lint(binary, tla, cfg, pluscal=False):
    proc = subprocess.run([
        binary, "lint", tla, "--cfg", cfg, "--format", "json", "--exit-zero",
        *(["--pluscal"] if pluscal else []),
    ], capture_output=True, text=True, encoding="utf-8", check=True)
    return json.loads(proc.stdout)


def verify_faulty_branch(binary, normal):
    # Lint reports at the Next entry point. Check the cause independently
    # by changing just the V1 target in a disposable copy of the pinned text.
    flagged = [(row["name"], d) for row in normal for d in row["diagnostics"]]
    assert len(flagged) == 1, flagged
    name, diag = flagged[0]
    assert name == "upstream/cf1s_folklore.ThreeCorrect", flagged
    assert (diag["source"], diag["severity"], diag["code"]) == (
        "tla", "warning", "unassigned-prime",
    ), diag
    assert "nSnt1F'" in diag["message"], diag
    path = UPSTREAM_DIR / "cf1s_folklore" / "cf1s_folklore.tla"
    source = path.read_bytes()
    lines = source.splitlines()
    assert lines[diag["line"] - 1].strip() == b"Next ==", diag
    typo = b"""IF pc[i] = "V1" THEN nSnt0F' = nSnt1F + 1"""
    assert typo in lines[53] and source.count(typo) == 1
    assert b"UNCHANGED" in lines[54] and b"nSnt1F" not in lines[54]
    with tempfile.TemporaryDirectory(prefix="moon-lint-control-") as tmp:
        fixed = Path(tmp) / path.name
        fixed.write_bytes(source.replace(typo, typo.replace(b"nSnt0F", b"nSnt1F")))
        remaining = lint(binary, fixed, path.with_name("ThreeCorrect.cfg"))
        assert not remaining, remaining
    print(f"LINT_CONTROL_OK {name} Faulty lines 54-55, Next line {diag['line']}")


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
                diagnostics = lint(binary, tla, cfg, pluscal)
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
    verify_faulty_branch(binary, normal)


if __name__ == "__main__":
    main()
