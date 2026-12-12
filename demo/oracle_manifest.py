"""Reviewed configuration IDs, independent of filesystem discovery."""
from collections import Counter
import json
from pathlib import Path

MANIFEST = Path(__file__).with_name("oracle_cases.json")


def require_cases(group, names):
    counts = Counter(names)
    entries = Counter(json.loads(MANIFEST.read_text(encoding="utf-8"))[group])
    repeated = sorted(name for name, count in entries.items() if count > 1)
    if repeated:
        raise AssertionError(f"{group}: duplicate IDs in manifest: {repeated}")
    expected = entries.keys()
    missing = expected - counts.keys()
    extra = counts.keys() - expected
    duplicates = sorted(name for name, count in counts.items() if count > 1)
    if missing or extra or duplicates:
        raise AssertionError(f"{group}: missing={sorted(missing)}, extra={sorted(extra)}, "
                             f"duplicates={duplicates}")
