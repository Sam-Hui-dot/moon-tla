"""Bind local evidence to its inputs. These digests are not signatures."""
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
DEMO = ROOT / "demo"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inputs():
    paths = [ROOT / "moon.mod", ROOT / "moon.pkg", *ROOT.glob("*.mbt"),
             *(ROOT / "cmd").rglob("*.mbt"), *(ROOT / "cmd").rglob("moon.pkg"),
             *(DEMO / "specs").rglob("*.cfg"), *(DEMO / "specs").rglob("*.tla")]
    paths += [DEMO / name for name in ("oracle_cases.json", "oracle_manifest.py",
              "verify_tlc.py", "verify_pcal.py", "verify_graph.py", "verification_evidence.py")]
    manifest = {p.relative_to(ROOT).as_posix(): digest(p) for p in paths}
    return hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()


def version(*args):
    return subprocess.check_output(args, cwd=ROOT, stderr=subprocess.STDOUT,
                                   encoding="utf-8").strip().splitlines()[0]


def environment(binary, jar):
    return {"inputs_sha256": inputs(), "binary_sha256": digest(binary),
            "moon": version("moon", "version"), "moonc": version("moonc", "-v"),
            "java": version("java", "-version"),
            "tlc": "v1.7.4", "jar_sha256": digest(jar)}
