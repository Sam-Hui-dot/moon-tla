"""Audit locally vendored files against the pinned GitHub source ZIP."""

import argparse
from pathlib import Path
from zipfile import ZipFile

REVISION = "efba04f0a2b0bafea3959d7564c0a3d4019b1cea"
UPSTREAM = Path(__file__).resolve().parent / "specs" / "upstream"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help=f"tlaplus/Examples archive at {REVISION}")
    args = parser.parse_args()
    prefix = f"Examples-{REVISION}/specifications/"
    with ZipFile(args.archive) as archive:
        if archive.comment != REVISION.encode():
            raise ValueError(f"Expected git archive of {REVISION}")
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
        "total_tla": 148, "library_files": 11, "library_tla": 9, "adjacent_library_tla": 5,
        "examples_tla": 134, "total_cfg": 317, "examples_cfg": 53,
    }:
        raise ValueError("Reconcile counts with upstream/README.md and THIRD_PARTY_NOTICES.md")


if __name__ == "__main__":
    main()
