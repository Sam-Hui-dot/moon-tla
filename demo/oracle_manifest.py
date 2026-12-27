"""Reviewed configuration IDs, independent of filesystem discovery."""
from collections import Counter
import json
from pathlib import Path

MANIFEST = Path(__file__).with_name("oracle_cases.json")


# Verdict, distinct/generated/depth, witness states/one-based anchor,
# distinct directed edges (None when safety stops before graph completion).
T20 = {
    "upstream/APspanning": ("OK", 26, 370, 9, 0, None, 76),
    "upstream/APspanning.Isolated": ("LIVENESS:Termination", 26, 597, 9, 9, 9, 76),
    "upstream/EnvironmentController": ("OK", 381, 807, 33, 0, None, 689),
    "upstream/EnvironmentController.Crash": ("OK", 121, 226, 31, 0, None, 225),
    "upstream/EnvironmentController.Immediate": ("OK", 4848, 8947, 48, 0, None, 7339),
    "upstream/EnvironmentController.NoTick": ("DEADLOCK", 1, 1, 1, 1, None, 0),
    "upstream/LockHS": ("OK", 28, 41, 10, 0, None, 40),
    "upstream/TLCSailfish1": ("OK", 904, 2688, 10, 0, None, 2487),
    "upstream/TLCSailfish1.ReachDone": ("INVARIANT:Falsy1", 52, 90, 7, 7, None, None),
    "upstream/kvstore": ("OK", 2641, 28585, 9, 0, None, 28584),
}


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
        # Append the new block to preserve the balanced T13–T19 partitions.
        ordered.sort(key=lambda name: (name in T20, name not in graphs,
                                       name.removeprefix("upstream/"), name))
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
