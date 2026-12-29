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
from oracle_manifest import T20, INDUSTRIAL


def synthetic_benchmark(industrial=False, baseline=False):
    samples = {}
    with tempfile.TemporaryDirectory() as tmp:
        matrix = bench.industrial_workloads() if industrial else bench.workloads(Path(tmp), extended=True)
        for name, _, _, stats, failure in matrix:
            rows = samples[name] = []
            order = (["Baseline"] if baseline else []) + ["Native", "TLC-1", "TLC-4"]
            for i in range(5):
                for label in order:
                    verdict = "OK"
                    if failure:
                        verdict = "LIVENESS" if label.startswith("TLC") else "LIVENESS:" + failure[0]
                    rows.append(dict(engine=label, round=i+1, workers=4 if label == "TLC-4" else 1,
                                     counts=list(stats), verdict=verdict, peak_mib=10-i,
                                     ms=(i+1) * (1 if label == "Native" else 3),
                                     witness=list(failure[1:]) if failure else [0, None]))
                order = order[1:] + order[:1]
    return dict(samples=samples, repeats=5, baseline_sha256="b" * 64 if baseline else None,
                environment={"binary_sha256": "a" * 64}, platform="test",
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
                with patch("sys.argv", ["receipt", "--staged"]):
                    receipt.main()
                with patch("sys.argv", ["receipt", "--check"]):
                    receipt.main()
                    git("add", "receipt.json")
                    with self.assertRaisesRegex(ValueError, "staged tree changed"):
                        receipt.main()
                receipt.main()
                self.assertNotIn("staged_tree", receipt.load(path))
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

    def test_industrial_completion_is_not_the_first_error_prefix(self):
        row = dict(name="industrial/MergeLegacy", verdict="INVARIANT:SkippedHistoryRetired",
                   tlc_verdict="INVARIANT:SkippedHistoryRetired", moon_distinct=10, tlc_distinct=10,
                   moon_generated=10, tlc_generated=10, moon_diam=2, tlc_diam=2,
                   trace_len=2, moon_witness_states=2, tlc_trace_len=2,
                   moon_loop_start=None, tlc_loop_start=None, completion=[18, 18, 2],
                   graph=dict(states=18, initial=9, edges=9), itf_sha256="a" * 64)
        self.assertEqual(receipt.check_tla(row)["distinct"], 10)
        for bad in (dict(completion=[10, 10, 2]), dict(graph=None), dict(itf_sha256="bad"),
                    dict(graph=dict(states=18, initial=8, edges=9)), dict(tlc_trace_len=3),
                    dict(moon_generated=11, tlc_generated=11)):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                receipt.check_tla({**row, **bad})

    def test_industrial_benchmark_rotation_and_inventory(self):
        data = synthetic_benchmark(industrial=True)
        self.assertEqual(receipt.summarize_bench(data, industrial=True)["processes"], 90)
        row = data["samples"]["industrial/KafkaOffload"][1]
        for bad in (dict(workers=4), dict(engine="Native"), dict(counts=[7, 17, 7]),
                    dict(witness=[1, 1]), dict(ms=-1), dict(peak_mib=math.inf)):
            copy_data = copy.deepcopy(data)
            copy_data["samples"]["industrial/KafkaOffload"][1] = {**row, **bad}
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                receipt.summarize_bench(copy_data, industrial=True)
        del data["samples"]["industrial/KafkaPair"]
        with self.assertRaises(ValueError):
            receipt.summarize_bench(data, industrial=True)

    def test_industrial_scan_requires_all_verdicts_and_no_unreviewed_findings(self):
        env = dict(binary_sha256="a" * 64)
        cases = [dict(name=n, verdict=r[0], diagnostics=[]) for n, r in INDUSTRIAL.items()]
        scan = dict(**env, cases=cases, archived=[], library=[])
        receipt.verify_industrial_scan(scan, env)
        for change in (dict(binary_sha256="x"), dict(cases=cases[:-1]), dict(archived=["new"]),
                       dict(cases=[{**cases[0], "verdict": "OK"}, *cases[1:]])):
            with self.assertRaises(ValueError):
                receipt.verify_industrial_scan({**scan, **change}, env)

    def test_parallel_timing_keeps_observed_depth_and_exact_serial_counts(self):
        run = synthetic_benchmark(industrial=True)
        key = "industrial/LedgerChaining"
        samples = run["samples"][key]
        samples[2]["counts"][2] += 1
        summary = receipt.summarize_bench(run, industrial=True)["workloads"][key]
        self.assertEqual(summary["tlc_4_depths"], [41, 40, 40, 40, 40])
        self.assertEqual(summary["counts"], [375963, 2207914, 40])
        for index, field, delta in [(0, 2, 1), (1, 2, 1), (2, 1, 1), (2, 0, -1), (2, 2, -2)]:
            changed = copy.deepcopy(run)
            changed["samples"][key][index]["counts"][field] += delta
            with self.assertRaises(ValueError):
                receipt.summarize_bench(changed, industrial=True)

    def test_industrial_record_binds_summary_timing_and_replays(self):
        data = synthetic_benchmark(industrial=True)
        env = dict(binary_sha256="a" * 64)
        cases = [dict(name=n, verdict=r[0], diagnostics=[]) for n, r in INDUSTRIAL.items()]
        record = dict(lint=dict(**env, cases=cases, archived=[], library=[]),
                      itf_sha256={k: "b" * 64 for k in receipt.COMPLETIONS},
                      oracle_java_ms=dict.fromkeys(INDUSTRIAL, 1.0), total_java_ms=len(INDUSTRIAL),
                      benchmark=receipt.summarize_bench(data, industrial=True), samples=data["samples"])
        receipt.verify_industrial_record(record, env)
        for bad in (dict(itf_sha256={}), dict(total_java_ms=0), dict(oracle_java_ms={})):
            with self.assertRaises(ValueError):
                receipt.verify_industrial_record({**record, **bad}, env)
        record["benchmark"]["workloads"]["industrial/IndexSmoke"]["medians"]["Native"]["peak_mib"] += 1
        with self.assertRaisesRegex(ValueError, "medians differ"):
            receipt.verify_industrial_record(record, env)

    def test_industrial_manifest_accepts_checked_in_sources(self):
        audit = receipt.audit_upstream
        audit.check_industrial_manifest(receipt.load(audit.INDUSTRIAL_MANIFEST))

    def test_industrial_rejects_pin_license_attribution_and_file_hash_tampering(self):
        audit = receipt.audit_upstream
        originals = receipt.load(audit.INDUSTRIAL_MANIFEST)
        for key in ("commit", "license", "repository", "attribution", "sha256"):
            changed = copy.deepcopy(originals)
            row = changed["pingcap"]
            if key == "sha256":
                row["files"]["DDL/FastAddIndex.tla"][key] = "0" * 64
            else:
                row[key] = "bogus"
            with self.subTest(key=key), self.assertRaises(ValueError):
                # Reject the manifest before accessing a ZIP in a clean CI checkout.
                audit.check_industrial_manifest(changed)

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

    def test_combined_matrix_requires_same_baseline_and_machine(self):
        data = synthetic_benchmark(industrial=True, baseline=True)
        industrial = receipt.summarize_bench(data, industrial=True)
        live = receipt.summarize_bench(synthetic_benchmark(baseline=True))
        receipt.verify_pair(live, industrial)
        self.assertEqual((live["processes"], industrial["processes"]), (200, 120))
        for key in ("platform", "processor", "logical_cpus", "baseline_sha256"):
            with self.assertRaises(ValueError):
                receipt.verify_pair(live, {**industrial, key: None})
        for value in ("a" * 64, "not-a-digest", None):
            with self.assertRaises(ValueError):
                receipt.summarize_bench({**data, "baseline_sha256": value}, industrial=True)

    def test_industrial_stuttering_requires_anchor_closing_step_and_graph(self):
        row = dict(name="industrial/KafkaStaleLive", verdict="LIVENESS:GroupStabilizes",
                   tlc_verdict="LIVENESS", moon_distinct=355, tlc_distinct=355,
                   moon_generated=1232, tlc_generated=1232, moon_diam=17, tlc_diam=17,
                   trace_len=9, moon_witness_states=8, tlc_trace_len=8,
                   moon_loop_start=8, tlc_loop_start=8, completion=[355, 1232, 17],
                   graph=dict(states=355, initial=1, edges=749), itf_sha256="b" * 64)
        self.assertEqual(receipt.check_tla(row)["loop_start"], 8)
        for change in (dict(moon_loop_start=7), dict(tlc_loop_start=7), dict(trace_len=8),
                       dict(completion=[136, 396, 7]), dict(graph=None), dict(itf_sha256="")):
            with self.assertRaises(ValueError):
                receipt.check_tla({**row, **change})

    def test_replay_rejects_wrong_itf_loop_before_running_cli(self):
        with tempfile.TemporaryDirectory() as tmp:
            itf = Path(tmp) / "loop.json"
            itf.write_text('{"states":[0,1,2,3,4,5,6,7],"loop":8}', encoding="utf-8")
            with self.assertRaisesRegex(AssertionError, "wrong ITF"):
                receipt.replay_industrial(None, None, None, itf, "industrial/KafkaStaleLive")

    def test_ablation_cannot_drop_or_relabel_a_run(self):
        data = receipt.load(receipt.ABLATION)
        receipt.summarize_ablation(data)
        for bad in (dict(engine="C"), dict(ms=0), dict(counts=[1, 2, 1]), dict(round=2)):
            changed = copy.deepcopy(data)
            changed["samples"]["FLASH N2D3"][0].update(bad)
            with self.assertRaises(ValueError):
                receipt.summarize_ablation(changed)
        for key, value in (("stages", {}), ("profile", {}), ("baseline_commit", "0" * 40)):
            with self.assertRaises(ValueError):
                receipt.summarize_ablation({**data, key: value})
        data["samples"]["GermanData N2D3"].pop()
        with self.assertRaises(ValueError):
            receipt.summarize_ablation(data)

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
