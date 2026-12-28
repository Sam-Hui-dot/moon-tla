"""Re-run the T22 cumulative Native experiment from four saved release binaries."""
import argparse
import json
from pathlib import Path
import tempfile

from benchmark_liveness import industrial_workloads, measure, workloads
from verification_evidence import digest
from verify_tlc import OUT_DIR


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for label in ("T21", "A", "B", "C"):
        parser.add_argument(label, type=Path)
    args = parser.parse_args()
    engines = [(name, path.resolve()) for name, path in vars(args).items()]
    hashes = {name: digest(path) for name, path in engines}
    if len(set(hashes.values())) != len(engines):
        parser.error("expected four distinct release binaries")
    samples = {}
    with tempfile.TemporaryDirectory() as tmp:
        for case in [*industrial_workloads(), *workloads(Path(tmp))]:
            name = case[0]
            if name not in {"industrial/KafkaOffload", "industrial/LedgerChaining",
                            "FLASH N2D3", "GermanData N2D3"}:
                continue
            samples[name] = []
            results = measure(engines, None, 3, *case, log=samples[name])
            print(name, {k: round(v[0], 3) for k, v in results.items()}, flush=True)
    if hashes != {name: digest(path) for name, path in engines}:
        raise RuntimeError("release binaries changed during the experiment")
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    target = OUT_DIR / "ablation-rerun.json"
    target.write_text(json.dumps(dict(binaries=hashes, samples=samples), indent=2) + "\n",
                      encoding="utf-8")
    print(target)


if __name__ == "__main__":
    main()
