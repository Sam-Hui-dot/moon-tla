"""Guard against silent loss of differential coverage without modifying fixtures."""
import argparse
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from unittest.mock import patch

import benchmark_matrix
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
                         {"tla": 529, "graphs": 233, "pluscal": 57})
        self.assertEqual([len(part["tla"]) + len(part["pluscal"]) for part in (left, right)],
                         [293, 293])
        self.assertEqual(len(set(verify_tlc.UPSTREAM_MODELS)), 105)
        self.assertEqual(len(verify_tlc.T16_GRAPH_CASES), 35)
        self.assertTrue(verify_tlc.T16_GRAPH_CASES <= set(full["graphs"]))
        for part in (left, right):
            self.assertIn(len(set(part["graphs"]) & verify_tlc.T16_GRAPH_CASES), (17, 18))
            t15 = {name for name in part["tla"]
                   if name.removeprefix("upstream/").split(".")[0] in verify_tlc.T15_MODELS
                   or name in verify_tlc.T15_GRAPH_CASES}
            self.assertEqual(len(t15), 11)
            self.assertTrue(t15 <= set(part["graphs"]))
            previous = set(part["tla"]) - verify_tlc.T16_GRAPH_CASES
            t14 = [name for name in previous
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

    def test_safety_pairs_only_toggle_symmetry(self):
        with tempfile.TemporaryDirectory() as tmp:
            cases = list(benchmark_matrix.matrix(Path(tmp)))
            pairs = {name: configs for name, _, configs, _ in cases if len(configs) == 2}
            self.assertEqual(set(pairs), {"SimpleAllocator C6R1", "SimpleAllocator C6R2",
                                          "GermanControl N3", "FLASH N2D3", "ACP_SB P3"})
            for name, (plain, sym) in pairs.items():
                with self.subTest(name=name):
                    original = plain.read_text(encoding="utf-8")
                    self.assertNotIn("SYMMETRY", original)
                    operator = "Perms" if name == "ACP_SB P3" else "Symmetry"
                    self.assertEqual(sym.read_text(encoding="utf-8"), original + f"SYMMETRY {operator}\n")
            self.assertIn("{r1, r2}", pairs["SimpleAllocator C6R2"][0].read_text(encoding="utf-8"))
            self.assertNotIn("{r1, r2}", pairs["SimpleAllocator C6R1"][0].read_text(encoding="utf-8"))

    def test_matrix_rejects_each_metric_and_verdict_drift(self):
        moon = dict(status_text="No errors", symmetry_applied=False,
                    distinct_states=4, states_generated=7, diameter=3)
        for key in ("verdict", *benchmark_matrix.COUNTERS):
            java = dict(moon, verdict="OK")
            java[key] = "DEADLOCK" if key == "verdict" else moon[key] + 1
            with self.subTest(key=key), patch.object(benchmark_matrix, "PeakMemoryRunner") as runner:
                runner.return_value.peak_mib = runner.return_value.wall_ms = 1
                with patch.object(benchmark_matrix, "run_moon_tla", return_value=(moon, 1)), \
                     patch.object(benchmark_matrix, "run_java_tlc", return_value=(java, 1)):
                    with self.assertRaisesRegex(AssertionError, "TLC round 1"):
                        benchmark_matrix.measure(None, None, 2, "tiny", None, [Path("tiny.cfg")], None)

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
