"""Audit specification headers, attributions and bytes against pinned Examples sources."""

import argparse
import json
import re
from pathlib import Path
from zipfile import ZipFile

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
        if not path.is_file():
            continue
        scanned += 1
        with path.open("rb") as stream:
            header = stream.read(8192).decode("utf-8-sig", errors="replace")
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

    return {"revision": REVISION, "archive_sha256": digest(archive_path),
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
