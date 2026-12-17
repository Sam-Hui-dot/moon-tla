"""Reviewed configuration IDs, independent of filesystem discovery."""
from collections import Counter
import json
from pathlib import Path

MANIFEST = Path(__file__).with_name("oracle_cases.json")


def case_ids(group, shard=None):
    entries = Counter(json.loads(MANIFEST.read_text(encoding="utf-8"))[group])
    repeated = sorted(name for name, count in entries.items() if count > 1)
    if repeated:
        raise AssertionError(f"{group}: duplicate IDs in manifest: {repeated}")
    if shard is None:
        return set(entries)
    index, total = shard
    if not 1 <= index <= total:
        raise ValueError("expected 1 <= INDEX <= TOTAL")
    # Graphs are extra checks on TLA+ runs, never independently scheduled.
    if group == "graphs":
        return entries.keys() & case_ids("tla", shard)
    # Keep the complete graph runs balanced too. Continue the round robin
    # across the boundary so odd-sized groups cannot skew the total.
    ordered = sorted(entries)
    if group == "tla":
        graphs = case_ids("graphs")
        # Interleave local and upstream models by basename. The full ID
        # breaks ties for examples such as DieHard and TwoPhase.
        ordered.sort(key=lambda name: (name not in graphs, name.removeprefix("upstream/"), name))
    elif group == "pluscal":
        # Give the odd final batch to the shard with fewer TLA+ cases.
        # Keep the other pairs in place (in particular Slush vs SimpleRegular).
        if total == 2 and len(ordered) % 2 and len(case_ids("tla")) % 2:
            return set(ordered[:-1][index - 1::total]) | ({ordered[-1]} if index == 2 else set())
    return set(ordered[index - 1::total])


def require_cases(group, names, shard=None):
    counts = Counter(names)
    expected = case_ids(group, shard)
    missing = expected - counts.keys()
    extra = counts.keys() - expected
    duplicates = sorted(name for name, count in counts.items() if count > 1)
    if missing or extra or duplicates:
        raise AssertionError(f"{group}: missing={sorted(missing)}, extra={sorted(extra)}, "
                             f"duplicates={duplicates}")
