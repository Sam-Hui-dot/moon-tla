"""Guard against silent loss of differential coverage without modifying fixtures."""
import argparse
import unittest
from collections import Counter
from pathlib import Path
from unittest.mock import patch

import verify_pcal
import verify_tlc


class OracleCoverageTest(unittest.TestCase):
    def test_shard_partition(self):
        def inventory(shard):
            tla = verify_tlc.oracle_cases(shard)
            batches = verify_pcal.pluscal_cases(verify_tlc.UPSTREAM_DIR, shard)
            self.assertTrue(all(configs for _, _, configs in batches))
            return {
                "tla": [name for name, *_ in tla],
                "graphs": [name for name, path, *_ in tla if verify_tlc.compare_graph(name, path)],
                "pluscal": [f"{algo}/{cfg.stem}" for _, algo, configs in batches for cfg in configs],
            }

        full = inventory(None)
        self.assertEqual(full, inventory((1, 1)))
        left, right = [inventory(verify_tlc.parse_shard(part)) for part in ("1/2", "2/2")]
        self.assertEqual({group: len(ids) for group, ids in full.items()},
                         {"tla": 472, "graphs": 176, "pluscal": 53})
        self.assertEqual([len(part["tla"]) + len(part["pluscal"]) for part in (left, right)],
                         [263, 262])
        self.assertEqual(len(set(verify_tlc.UPSTREAM_MODELS)), 100)
        for part in (left, right):
            t14 = [name for name in part["tla"]
                   if name.removeprefix("upstream/").split(".")[0] in verify_tlc.T14_MODELS
                   or name.startswith("upstream/SimpleAllocator.C")]
            self.assertEqual(len(t14), 18)
            self.assertEqual(len(set(t14) & set(part["graphs"])), 16)
            added = [name for name in part["tla"]
                     if name.removeprefix("upstream/").split(".")[0] in verify_tlc.T13_MODELS]
            self.assertEqual(len(added), 24)
            self.assertEqual(len(set(added) & set(part["graphs"])), 10)
        for group, names in full.items():
            with self.subTest(group=group):
                self.assertLessEqual(abs(len(left[group]) - len(right[group])), 1)
                self.assertTrue(left[group] and right[group])
                self.assertTrue(set(left[group]).isdisjoint(right[group]))
                self.assertEqual(Counter(left[group] + right[group]), Counter(names))
                for index, subset in enumerate((left, right), 1):
                    verify_tlc.require_cases(group, subset[group], (index, 2))

    def test_invalid_shards(self):
        for arg in ("0/2", "3/2", "1/0", "1", "-1/2", "1/2/3", "x/y"):
            with self.subTest(arg=arg), self.assertRaises(argparse.ArgumentTypeError):
                verify_tlc.parse_shard(arg)

    def test_shard_rejects_missing_and_foreign_results(self):
        first = [name for name, *_ in verify_tlc.oracle_cases((1, 2))]
        foreign = verify_tlc.oracle_cases((2, 2))[0][0]
        with self.assertRaisesRegex(AssertionError, "missing=.*extra="):
            verify_tlc.require_cases("tla", first[1:] + [foreign], (1, 2))

    def test_duplicate_in_manifest(self):
        with patch("oracle_manifest.MANIFEST") as manifest:
            manifest.read_text.return_value = '{"graphs": ["DieHard", "DieHard"]}'
            with self.assertRaisesRegex(AssertionError, "manifest.*DieHard"):
                verify_tlc.require_cases("graphs", ["DieHard"])

    def test_missing_named_config_in_both_suites(self):
        original = Path.glob

        def omit_one(directory, pattern):
            for path in original(directory, pattern):
                if path != verify_tlc.UPSTREAM_DIR / "MCReachable" / "N2.cfg":
                    yield path

        with patch.object(Path, "glob", omit_one):
            with self.assertRaisesRegex(AssertionError, "MCReachable.N2"):
                verify_tlc.oracle_cases()
            with self.assertRaisesRegex(AssertionError, "Reachable/N2"):
                verify_pcal.pluscal_cases(verify_tlc.UPSTREAM_DIR)

    def test_missing_graph(self):
        with patch.object(verify_tlc, "T8_GRAPH_CASES", set()):
            with self.assertRaisesRegex(AssertionError, "MCReachable.N2"):
                verify_tlc.oracle_cases()

    def test_replaced_configuration(self):
        names = [name for name, *_ in verify_tlc.oracle_cases()]
        names[names.index("DieHard")] = "TwoPhase"
        with self.assertRaisesRegex(AssertionError, "DieHard.*duplicates=.*TwoPhase"):
            verify_tlc.require_cases("tla", names)

    def test_missing_completed_graph(self):
        rows = [dict(name=name, graph={} if verify_tlc.compare_graph(name, tla) else None)
                for name, tla, *_ in verify_tlc.oracle_cases()]
        next(row for row in rows if row["name"] == "upstream/MCReachable.N2")["graph"] = None
        with self.assertRaisesRegex(AssertionError, "MCReachable.N2"):
            verify_tlc.verify_results(rows, [])

    def test_unapproved_witness(self):
        row = dict(name="DieHard", moon_witness_states=2, moon_loop_start=None,
                   tlc_trace_len=3, tlc_loop_start=None)
        with self.assertRaisesRegex(AssertionError, "DieHard"):
            verify_tlc.exact_oracle_matches([row], [])

    def test_allowed_difference_can_disappear(self):
        row = dict(name="StarvationBuggy", moon_witness_states=2, moon_loop_start=1,
                   tlc_trace_len=2, tlc_loop_start=1)
        self.assertEqual(verify_tlc.exact_oracle_matches([row], []), (1, []))

    def test_unapproved_pluscal_difference(self):
        row = dict(name="Reachable/N2", stats=[[1, 1, 1], [2, 2, 2]], witnesses=[])
        with self.assertRaisesRegex(AssertionError, "PlusCal/Reachable/N2"):
            verify_tlc.exact_oracle_matches([], [row])


if __name__ == "__main__":
    unittest.main()
