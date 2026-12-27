"""Adversarial receipt tests. No jar, build, archive or prior run required."""
import argparse
import copy
import math
import subprocess
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import benchmark_liveness as bench
import generate_verification_receipt as receipt
import verification_evidence
from oracle_manifest import T20


def synthetic_benchmark():
    samples = {}
    with tempfile.TemporaryDirectory() as tmp:
        for name, _, _, stats, failure in bench.workloads(Path(tmp), extended=True):
            rows = samples[name] = []
            order = ["Native", "TLC-1", "TLC-4"]
            for i in range(5):
                for label in order:
                    verdict = "OK"
                    if failure:
                        verdict = "LIVENESS" if label != "Native" else "LIVENESS:" + failure[0]
                    rows.append(dict(engine=label, round=i+1, workers=4 if label == "TLC-4" else 1,
                                     counts=list(stats), verdict=verdict, peak_mib=10-i,
                                     ms=(i+1) * (1 if label == "Native" else 3),
                                     witness=list(failure[1:]) if failure else [0, None]))
                order = order[1:] + order[:1]
    return dict(samples=samples, repeats=5, baseline_sha256=None, platform="test",
                processor="test", logical_cpus=4)


class ReceiptTests(unittest.TestCase):
    def test_existing_binary_candidates(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            with self.assertRaises(FileNotFoundError):
                receipt.built_binary(folder)
            plain, exe = folder / "main", folder / "main.exe"
            plain.touch()
            self.assertEqual(receipt.built_binary(folder), plain)
            exe.touch()
            self.assertEqual(receipt.built_binary(folder), exe)
            plain.unlink()
            self.assertEqual(receipt.built_binary(folder), exe)

    def test_witness_names(self):
        self.assertEqual(receipt.witness_filename("upstream/APspanning"),
                         "APspanning-APspanning-witness.json")
        self.assertEqual(receipt.witness_filename("upstream/APspanning.Isolated"),
                         "APspanning-Isolated-witness.json")

    def test_check_keeps_source_branch_across_fast_forward_and_detached_head(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "receipt.json"

            def git(*args):
                subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.org",
                                "-c", "commit.gpgsign=false", *args], cwd=root, check=True,
                               capture_output=True)

            git("init", "-b", "integration")
            git("commit", "--allow-empty", "-m", "base")
            git("switch", "-c", "feature")
            source = root / "eval.mbt"
            source.write_text("original", encoding="utf-8")
            git("add", "eval.mbt")
            git("commit", "-m", "source")

            def report(_):
                return dict(oracle=dict(total=660),
                            liveness=receipt.summarize_bench(synthetic_benchmark()))

            with patch.object(receipt, "ROOT", root), patch.object(verification_evidence, "ROOT", root), \
                 patch.object(receipt, "RECEIPT", path), patch.object(receipt, "assemble", report), \
                 patch("sys.argv", ["receipt"]), patch("builtins.print"):
                receipt.main()
                self.assertEqual(receipt.load(path)["branch"], "feature")
                git("add", "receipt.json")
                git("commit", "-m", "receipt")
                git("switch", "integration")
                git("merge", "--ff-only", "feature")
                with patch("sys.argv", ["receipt", "--check"]):
                    receipt.main()
                    git("switch", "--detach")
                    receipt.main()
                    source.write_text("changed", encoding="utf-8")
                    with self.assertRaises(subprocess.CalledProcessError):
                        receipt.main()

    def test_duplicate_json_keys(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "duplicate"
            p.write_text('{"graph":null,"graph":{}}', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "duplicate key"):
                receipt.load(p)

    def test_worker_argument(self):
        self.assertEqual(bench.worker_list("1,4,auto"), ["1", "4", "auto"])
        for bad in ("", "0", "-1", "01", "1,1", "1,4,", "1,four"):
            with self.assertRaises(argparse.ArgumentTypeError):
                bench.worker_list(bad)

    def test_tlc_banner_must_confirm_requested_workers(self):
        with patch.object(bench, "run_java_tlc", return_value=({"raw": "with 1 worker on 4 cores"}, 1)) as run:
            with self.assertRaisesRegex(AssertionError, "worker count"):
                bench.measure([("TLC-4", None)], None, 1, "case", None, None, (1, 1, 1),
                              None, workers={"TLC-4": "4"})
            self.assertEqual(run.call_args.kwargs["workers"], "4")

    def test_oracle_requires_full_suite(self):
        with self.assertRaisesRegex(AssertionError, "missing="):
            receipt.summarize_oracle([], [])

    def test_t20_reference_and_closed_trace(self):
        row = dict(name="upstream/APspanning.Isolated", verdict="LIVENESS:Termination",
                   tlc_verdict="LIVENESS", moon_distinct=26, tlc_distinct=26,
                   moon_generated=597, tlc_generated=597, moon_diam=9, tlc_diam=9,
                   moon_witness_states=9, tlc_trace_len=9, trace_len=10, moon_loop_start=9,
                   tlc_loop_start=9, graph=dict(states=26, initial=1, edges=76))
        self.assertEqual(receipt.check_tla(row)["loop_start"], 9)
        for bad in (dict(tlc_verdict="OK"), dict(tlc_distinct=25), dict(tlc_diam=8),
                    dict(tlc_loop_start=0), dict(trace_len=9), dict(moon_loop_start=8),
                    dict(moon_generated=0, tlc_generated=0), dict(graph=None),
                    dict(graph=dict(states=26, initial=1, edges=75)),
                    dict(graph=dict(states=25, initial=1, edges=76)),
                    dict(moon_diam=8, tlc_diam=8)):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                receipt.check_tla({**row, **bad})

    def test_pluscal_all_four_runs_required(self):
        row = dict(name="QueensPluscal/UnfairTermination", expected="LIVENESS:Termination",
                   moon_check="LIVENESS:Termination", vendored_java="LIVENESS",
                   fresh_java="LIVENESS", moon_translation_java="LIVENESS",
                   stats=[[786, 2972, 17]] * 4, witnesses=[[16, 16]] * 3 + [[1, 1]], graph=None)
        receipt.check_pcal(row)
        for bad in (dict(stats=[]), dict(witnesses=[]), dict(moon_translation_java="OK"),
                    dict(witnesses=[[0, None]] * 4), dict(stats=row["stats"][:3] + [[786, 2971, 17]])):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                receipt.check_pcal({**row, **bad})

    def test_replay_rejects_an_illegal_middle_edge(self):
        edges = {(0, 1), (1, 2), (2, 3)}
        receipt.replay([0, 1, 2, 3], {0}, edges, "legal")
        for path in ([1, 2, 3], [0, 1, 3], [0, 2, 1, 3], []):
            with self.assertRaises(ValueError):
                receipt.replay(path, {0}, edges, "bad")

    def test_matrix_medians(self):
        run = synthetic_benchmark()
        result = receipt.summarize_bench(run)
        self.assertEqual(result["processes"], 150)
        self.assertEqual(len(T20.keys() & result["workloads"].keys()), 2)
        self.assertEqual(result["workloads"]["FLASH N2D3"]["medians"]["TLC-4"],
                         {"ms": 9, "peak_mib": 8, "time_over_native": 3})

    def test_recorded_matrix_rejects_missing_engine_and_ratio_drift(self):
        report = receipt.summarize_bench(synthetic_benchmark())
        receipt.verify_recorded_matrix(report)
        cells = report["workloads"]["FLASH N2D3"]["medians"]
        cells["TLC-4"]["time_over_native"] = 4
        with self.assertRaisesRegex(ValueError, "speed ratio"):
            receipt.verify_recorded_matrix(report)
        del cells["TLC-4"]
        with self.assertRaisesRegex(ValueError, "missing engine"):
            receipt.verify_recorded_matrix(report)

    def test_matrix_rejects_bad_samples(self):
        run = synthetic_benchmark()
        for field, bad in (("ms", math.nan), ("ms", 0), ("peak_mib", math.inf),
                           ("peak_mib", -1), ("peak_mib", True), ("workers", 1),
                           ("engine", "TLC-1"), ("round", 2), ("verdict", "OK"),
                           ("witness", [6, 5]), ("counts", [5455, 15113, 20])):
            changed = copy.deepcopy(run)
            changed["samples"]["MCChangRoberts Termination5"][2][field] = bad
            with self.subTest(field=field), self.assertRaises(ValueError):
                receipt.summarize_bench(changed)

    def test_missing_workload_or_round(self):
        run = synthetic_benchmark()
        run["samples"]["FLASH N2D3"].pop()
        with self.assertRaisesRegex(ValueError, "missing samples"):
            receipt.summarize_bench(run)
        del run["samples"]["FLASH N2D3"]
        with self.assertRaisesRegex(ValueError, "incomplete"):
            receipt.summarize_bench(run)

    def test_wrong_oracle_hash_rejected_before_aggregation(self):
        with patch.object(receipt, "load", return_value={"files": {}}), \
             patch.object(receipt, "digest", return_value="bad"):
            with self.assertRaisesRegex(ValueError, "hashes differ"):
                receipt.assemble(None)


if __name__ == "__main__":
    unittest.main()
