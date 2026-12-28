"""Audit specification headers, attributions and bytes against pinned Examples sources."""

import argparse
import json
import re
from pathlib import Path
from zipfile import ZipFile

from oracle_manifest import INDUSTRIAL_DIR, industrial_cases
from verification_evidence import digest, inputs

REVISION = "efba04f0a2b0bafea3959d7564c0a3d4019b1cea"
ROOT = Path(__file__).resolve().parents[1]
SPECS = ROOT / "demo" / "specs"
UPSTREAM = SPECS / "upstream"
DEFAULT_ARCHIVE = ROOT / "demo" / ".tlc-cache" / f"Examples-{REVISION}.zip"
T20_SOURCES = {
    "APspanning": "spanning", "EnvironmentController": "detector_chan96",
    "TLCSailfish1": "dag-consensus", "LockHS": "locks_auxiliary_vars", "kvstore": "btree",
}
LICENSES = (
    "LICENSE-byihive", "MCKVsnap/LICENSE",
    "_libraries/LICENSE-CommunityModules", "_libraries/LICENSE-tlapm",
)
HEADER = re.compile(r"copyright\b|©|\(c\)\s*\d{4}|licen[cs]e\b|SPDX-|redistribution and use", re.I)
# Require a registration for each actual attribution, excluding boilerplate
# such as "the above copyright notice" and the Apache appendix template.
ATTRIBUTION = re.compile(r"(?:copyright\b\s*(?:\(c\)|©)?|©|\(c\))\s*\d{4}.*", re.I)


def audit_licenses():
    notices = {
        name: (ROOT / name).read_text(encoding="utf-8")
        for name in ("THIRD_PARTY_NOTICES.md", "NOTICE")
    }
    if (ROOT / "NOTICE").read_bytes() != (ROOT / "docs" / "NOTICE").read_bytes():
        raise ValueError("docs/NOTICE differs from NOTICE")

    def registered(text, path):
        for name, contents in notices.items():
            if text not in contents:
                raise ValueError(f"{path}: missing {text!r} in {name}")

    for name in LICENSES:
        path = UPSTREAM / name
        if not path.is_file() or not path.read_bytes().strip():
            raise ValueError(f"Missing or empty license: {path}")
        registered(f"demo/specs/upstream/{name}", path)

    vouchers, bundled, holders = set(), set(), set()
    scanned = 0
    for path in sorted(SPECS.rglob("*")):
        if INDUSTRIAL_DIR in path.parents or not path.is_file():
            continue
        scanned += 1
        header = path.read_bytes().decode("utf-8-sig", errors="replace")
        if not HEADER.search(header):
            continue
        license_file = path.name.startswith("LICENSE")
        if path == UPSTREAM / "README.md":
            # The inventory quotes the source notices.
            continue
        credits = [m.group().rstrip(" .*)") for m in ATTRIBUTION.finditer(header)]
        for credit in credits:
            if "MIT License" in header and (
                "The TLA+ project and other contributors" in credit
                or credit == "Copyright (c) 2019 TLA+"
            ):
                continue
            registered(credit, path)
            holders.add(credit)
        if license_file or ("MIT License" in header and credits):
            continue
        if "subject to the license that is bundled" in header:
            if path.name not in notices["THIRD_PARTY_NOTICES.md"]:
                raise ValueError(f"Unregistered bundled LICENSE reference: {path}")
            bundled.add(path)
        elif "Apache License 2.0" in header and credits:
            registered("Apache License 2.0", path)
            registered(path.relative_to(UPSTREAM).as_posix(), path)
            vouchers.add(path)
        else:
            raise ValueError(f"Review independent copyright or license header: {path}")

    for name in ("VoucherLifeCycle/VoucherLifeCycle.cfg", "MCKVsnap/ClientCentric.tla"):
        if not (UPSTREAM / name).is_file():
            raise ValueError(f"Missing licensed source: {name}")
        registered(name, UPSTREAM / name)
    registered("BSD-2-Clause", UPSTREAM / "MCKVsnap/LICENSE")
    if len(vouchers) != 9 or len(bundled) != 8 or len(holders) != 4:
        raise ValueError("Reconcile independent notices with the pinned source inventory")
    registered("EnvironmentController.tla", UPSTREAM / "EnvironmentController")
    print(f"License audit: {scanned} files, {len(holders)} non-MIT attributions, "
          f"{len(vouchers)} Apache modules, {len(bundled)} bundled LICENSE references")
    return {
        "scanned": scanned, "non_mit_attributions": sorted(holders),
        "apache_2_0": sorted(p.relative_to(UPSTREAM).as_posix() for p in vouchers)
                       + ["VoucherLifeCycle/VoucherLifeCycle.cfg"],
        "bsd_2_clause": ["MCKVsnap/ClientCentric.tla"],
        "tlapm_bsd_style": sorted(p.relative_to(UPSTREAM).as_posix()
                                  for p in (UPSTREAM / "_libraries").glob("*.tla")
                                  if p.stem in {"FiniteSetTheorems", "NaturalsInduction",
                                                "TLAPS", "WellFoundedInduction"}),
        "tlapm_license": "_libraries/LICENSE-tlapm",
        "bundled_references": sorted(p.relative_to(UPSTREAM).as_posix() for p in bundled),
    }


INDUSTRIAL_MANIFEST = ROOT / "demo/industrial_sources.json"
PINS = {
    "pingcap": ("pingcap/tla-plus", "da5121c0e04e930360ca9a6efd4c84bc8ce2c0b9", "Apache-2.0"),
    "bookkeeper": ("vanlightly/bookkeeper-tlaplus", "fe199dc717b5723f5308aca74eda6ab3b03917e5", "MIT"),
    "kafka": ("vanlightly/kafka-tlaplus", "3950008779f5fcc2b35669de2507238422cfeed0", "MIT"),
    "cosmos": ("Azure/azure-cosmos-tla", "a8357c9c0a8d0ed710c68a64bc3a9ed0dc860a8a", "MIT"),
}


def check_industrial_manifest(data):
    if data.keys() != PINS.keys():
        raise ValueError("industrial repository inventory differs")
    notices = [(ROOT / path).read_text(encoding="utf-8")
               for path in ("NOTICE", "docs/NOTICE", "THIRD_PARTY_NOTICES.md")]
    if (ROOT / "demo/.moonignore").read_text(encoding="utf-8").splitlines()[-1] != "*":
        raise ValueError("demo must stay excluded from Mooncakes")
    if (ROOT / "NOTICE").read_bytes() != (ROOT / "docs/NOTICE").read_bytes():
        raise ValueError("NOTICE copies differ")
    for key, (repo, sha, license_id) in PINS.items():
        row = data[key]
        if (row["repository"], row["commit"], row["license"]) != (repo, sha, license_id):
            raise ValueError(f"industrial pin mismatch: {key}")
        for token in (f"{repo} @ {sha}", f"{license_id}   demo/specs/industrial/{key}/LICENSE",
                      row["attribution"]):
            if not token or any(token not in text for text in notices):
                raise ValueError(f"industrial attribution missing: {key} {token}")
        for relative, spec in row["files"].items():
            path = INDUSTRIAL_DIR / key / relative
            if not path.resolve().is_relative_to((INDUSTRIAL_DIR / key).resolve()) or digest(path) != spec["sha256"]:
                raise ValueError(f"industrial SHA-256 mismatch: {path}")


def audit_industrial():
    from collections import Counter
    data = json.loads(INDUSTRIAL_MANIFEST.read_text(encoding="utf-8"))
    check_industrial_manifest(data)
    readme = INDUSTRIAL_DIR / "README.md"
    expected = {readme}
    counts = Counter()
    for key, (repo, sha, license_id) in PINS.items():
        row = data[key]
        archive = DEFAULT_ARCHIVE.parent / f"{sha[:12]}.zip"
        if not archive.is_file():
            raise FileNotFoundError(f"Save https://codeload.github.com/{repo}/zip/{sha} as {archive}")
        with ZipFile(archive) as source:
            if source.comment != sha.encode():
                raise ValueError(f"industrial git archive revision differs: {key}")
            prefix = source.namelist()[0]
            if "LICENSE" not in row["files"]:
                raise ValueError(f"missing industrial license: {key}")
            license_text = source.read(prefix + "LICENSE").decode("utf-8")
            if license_id == "MIT" and row["attribution"] not in license_text:
                raise ValueError(f"copyright differs: {key}")
            for relative, spec in row["files"].items():
                path = INDUSTRIAL_DIR / key / relative
                expected.add(path)
                if spec["origin"] == "upstream":
                    if path.read_bytes() != source.read(prefix + relative):
                        raise ValueError(f"industrial upstream bytes differ: {path}")
                elif spec["origin"] != "local" or not path.match("Bounded*.cfg"):
                    raise ValueError(f"invalid local industrial file: {path}")
                counts[spec["origin"] + (path.suffix or ".license")] += 1
    actual = {p for p in INDUSTRIAL_DIR.rglob("*") if p.is_file()}
    if actual != expected or counts != {"upstream.tla": 8, "upstream.cfg": 9,
                                        "upstream.license": 4, "local.cfg": 9}:
        raise ValueError(f"industrial inventory differs: {actual ^ expected} {counts}")
    scheduled = {cfg for _, _, cfg, _ in industrial_cases()}
    archived = {INDUSTRIAL_DIR / "pingcap/ResolvedTS/MC.cfg",
                INDUSTRIAL_DIR / "kafka/groupprotocol/consumergroup/cg_issue2_stale_fenced_crash.cfg"}
    if scheduled != set(INDUSTRIAL_DIR.rglob("*.cfg")) - archived:
        raise ValueError("industrial scheduling inventory differs")
    print("Industrial audit:", dict(counts))
    return dict(sources=data, counts=dict(counts), readme_sha256=digest(readme),
                manifest_sha256=digest(INDUSTRIAL_MANIFEST))


def audit(archive_path):
    licenses = audit_licenses()
    prefix = f"Examples-{REVISION}/specifications/"
    with ZipFile(archive_path) as archive:
        # Check the original directory as well as the global source pool.
        for model, source in T20_SOURCES.items():
            base = prefix + source + "/"
            for member in archive.namelist():
                if member.startswith(base) and Path(member).name.lower().startswith("license"):
                    raise ValueError(f"Review new independent notice: {member}")
            for path in (UPSTREAM / model).iterdir():
                if path.suffix == ".tla" or path.name in ("kvstore.cfg", "LockHS.cfg"):
                    if path.read_bytes() != archive.read(base + path.name):
                        raise ValueError(f"Source path or bytes differ: {path}")

        if archive.comment != REVISION.encode():
            raise ValueError(f"Expected git archive of {REVISION}")
        for local, source in (("LICENSE-byihive", "byihive/LICENSE"),
                              ("MCKVsnap/LICENSE", "KeyValueStore/LICENSE")):
            # Windows checkouts may use CRLF for license text only.
            stored = (UPSTREAM / local).read_bytes().replace(b"\r\n", b"\n")
            if stored != archive.read(prefix + source).replace(b"\r\n", b"\n"):
                raise ValueError(f"License differs from the pinned source: {local}")
        originals = {
            (Path(name).suffix, archive.read(name))
            for name in archive.namelist()
            if name.startswith(prefix) and name.endswith((".tla", ".cfg"))
        }

    library = UPSTREAM / "_libraries"
    central = set(library.rglob("*.tla"))
    modules = set(UPSTREAM.rglob("*.tla"))
    adjacent = set()
    for path in sorted(modules - central):
        same_name = library / path.name
        if same_name in central:
            if path.read_bytes() != same_name.read_bytes():
                raise ValueError(f"Library copy differs from {same_name}: {path}")
            adjacent.add(path)
        elif (".tla", path.read_bytes()) not in originals:
            raise ValueError(f"Unrecognized module: {path}")

    configs = list(UPSTREAM.rglob("*.cfg"))
    verbatim = [p for p in configs if (".cfg", p.read_bytes()) in originals]
    counts = {
        "total_tla": len(modules),
        "library_files": sum(p.is_file() for p in library.rglob("*")),
        "library_tla": len(central),
        "adjacent_library_tla": len(adjacent),
        "examples_tla": len(modules - central - adjacent),
        "total_cfg": len(configs),
        "examples_cfg": len(verbatim),
    }
    print(counts)
    for path in sorted(adjacent):
        print("Library copy", path.relative_to(UPSTREAM).as_posix())
    if counts != {
        "total_tla": 230, "library_files": 11, "library_tla": 9, "adjacent_library_tla": 5,
        "examples_tla": 216, "total_cfg": 595, "examples_cfg": 69,
    }:
        raise ValueError("Reconcile counts with upstream/README.md and THIRD_PARTY_NOTICES.md")

    return {"industrial": audit_industrial(), "revision": REVISION, "archive_sha256": digest(archive_path),
            "inputs_sha256": inputs(), "counts": counts, "licenses": licenses,
            "notices": {name: digest(ROOT / name) for name in
                        ("NOTICE", "docs/NOTICE", "THIRD_PARTY_NOTICES.md")}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, nargs="?", default=DEFAULT_ARCHIVE)
    target = ROOT / "demo/out/upstream-audit.json"
    args = parser.parse_args()
    if not args.archive.is_file():
        parser.error(f"Supply the pinned Examples ZIP or save it at {DEFAULT_ARCHIVE}")
    target.unlink(missing_ok=True)
    result = audit(args.archive)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
