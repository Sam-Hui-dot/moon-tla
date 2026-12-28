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


# Verdict, distinct/generated/depth, witness length, anchor and complete
# directed edges. A safety prefix is checked separately from the full graph.
INDUSTRIAL = {
    "industrial/MergeHistory": ("DEADLOCK", 18, 18, 2, 2, None, 9),
    "industrial/MergeLegacy": ("INVARIANT:SkippedHistoryRetired", 10, 10, 2, 2, None, 9),
    "industrial/Rollback": ("DEADLOCK", 77, 117, 15, 14, None, 108),
    "industrial/DoubleConversion": ("INVARIANT:FirstTransitionStable", 3, 3, 3, 3, None, 140),
    "industrial/LegacyPhase": ("INVARIANT:CurrentRollbackStartsDeleteOnly", 2, 2, 2, 2, None, 52),
    "industrial/IndexSmoke": ("OK", 560, 2207, 34, 0, None, 1333),
    "industrial/ResolvedTS": ("OK", 6092, 19310, 22, 0, None, 10922),
    "industrial/KafkaLive": ("OK", 7, 17, 7, 0, None, 7),
    "industrial/KafkaPair": ("OK", 997, 3849, 19, 0, None, 2720),
    "industrial/KafkaOffload": ("OK", 19489, 101119, 27, 0, None, None),
    "industrial/LedgerChaining": ("OK", 375963, 2207914, 40, 0, None, None),
    "industrial/CosmosEventual": ("OK", 623, 623, 34, 0, None, 622),
    "industrial/CosmosStrong": ("OK", 26, 26, 26, 0, None, 25),
    "industrial/CosmosSession": ("OK", 26, 26, 26, 0, None, 25),
}

T22 = {
    "industrial/KafkaStale": ("INVARIANT:NoIllegalState", 136, 396, 7, 7, None, 749),
    "industrial/KafkaStaleLive": ("LIVENESS:GroupStabilizes", 355, 1232, 17, 8, 8, 749),
}
INDUSTRIAL.update(T22)

# Exhaustive search without first-error stopping: distinct/generated/depth.
COMPLETIONS = {
    "industrial/KafkaStale": (355, 1232, 17),
    "industrial/KafkaStaleLive": (355, 1232, 17),
    "industrial/MergeHistory": (18, 18, 2),
    "industrial/MergeLegacy": (18, 18, 2),
    "industrial/Rollback": (79, 119, 16),
    "industrial/DoubleConversion": (95, 151, 15),
    "industrial/LegacyPhase": (41, 57, 12),
}

INDUSTRIAL_DIR = MANIFEST.parent / "specs/industrial"


def industrial_cases():
    for tag, module, config in (
        ("MergeHistory", "FastAddIndexMergeHistory", ""),
        ("MergeLegacy", "FastAddIndexMergeHistory", "LegacyWitness"),
        ("Rollback", "FastAddIndexRollback", ""),
        ("DoubleConversion", "FastAddIndexRollback", "DoubleConversionWitness"),
        ("LegacyPhase", "FastAddIndexRollback", "LegacyPhaseWitness"),
        ("IndexSmoke", "FastAddIndex", "Smoke"),
    ):
        tla = INDUSTRIAL_DIR / "pingcap/DDL" / (module + ".tla")
        yield "industrial/" + tag, tla, tla.with_name(module + config + ".cfg"), True
    tla = INDUSTRIAL_DIR / "pingcap/ResolvedTS/MC.tla"
    yield "industrial/ResolvedTS", tla, tla.with_name("BoundedOneKey.cfg"), True
    tla = INDUSTRIAL_DIR / "bookkeeper/LedgerChaining.tla"
    yield "industrial/LedgerChaining", tla, tla.with_suffix(".cfg"), True
    for prefix, path, configs in (
        ("Kafka", "kafka/groupprotocol/consumergroup/consumer_group_protocol.tla",
         ("Live", "Pair", "Offload", "Stale", "StaleLive")),
        ("Cosmos", "cosmos/scenario1/swscop.tla", ("Eventual", "Strong", "Session")),
    ):
        tla = INDUSTRIAL_DIR / path
        for tag in configs:
            yield "industrial/" + prefix + tag, tla, tla.with_name(f"Bounded{tag}.cfg"), True


def state_limit(name):
    if name == "upstream/SimpleRegular":
        return 400_000
    if name in INDUSTRIAL and INDUSTRIAL[name][1] > 200_000:
        return INDUSTRIAL[name][1] + 1
    return None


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
        ordered.sort(key=lambda name: (name in T22, name in INDUSTRIAL, name in T20, name not in graphs,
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
