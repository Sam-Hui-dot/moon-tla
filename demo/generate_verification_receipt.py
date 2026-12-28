"""Create a T22 receipt from a completed full oracle, raw benchmark and ZIP audit."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import re
from statistics import median
import subprocess
import tempfile

import audit_upstream
from benchmark_liveness import benchmark_counts_match, industrial_workloads, workloads
from oracle_manifest import T20, INDUSTRIAL, COMPLETIONS, case_ids, industrial_cases
from verification_evidence import DEMO, ROOT, digest, inputs, version
from verify_graph import valuation, value_key
from verify_pcal import EXPECTED_FAILURES, PLUSCAL_MODELS
from verify_tlc import (CACHE_DIR, OUT_DIR, TLC_SHA1, UPSTREAM_DIR, built_binary, is_official_jar,
                        itf_filename, normalize_moon_verdict, replay_industrial, run_moon_tla,
                        verify_results, witness_filename)

RECEIPT = ROOT / "docs/verification-receipt.json"
ORACLE_FILES = ("tlc-oracle-results.json", "pcal-oracle-results.json")
PCAL_ENTRIES = {algo: entry for entry, algo in PLUSCAL_MODELS}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def load(path):
    def unique(pairs):
        data = dict(pairs)
        require(len(data) == len(pairs), f"duplicate key in {path}")
        return data
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def counters(stats, name):
    require(len(stats) == 3 and all(type(x) is int and x > 0 for x in stats)
            and stats[1] >= stats[0] >= stats[2], f"{name}: invalid counters")


def witness(verdict, length, anchor, name):
    require(type(length) is int and length >= 0, f"{name}: invalid witness length")
    if verdict.startswith("LIVENESS:"):
        require(type(anchor) is int and 1 <= anchor <= length, f"{name}: invalid loop")
    else:
        require(anchor is None and (length == 0) == (verdict == "OK"),
                f"{name}: unexpected witness")


def graph_check(graph, stats, name):
    if graph is not None:
        require(set(graph) == {"states", "initial", "edges"}
                and all(type(x) is int for x in graph.values())
                and graph["states"] == stats[0] and 1 <= graph["initial"] <= stats[0]
                and stats[0] - graph["initial"] <= graph["edges"] <= stats[1] - graph["initial"],
                f"{name}: inconsistent graph")


def check_tla(row):
    name, verdict = row["name"], row["verdict"]
    require(re.fullmatch(r"OK|DEADLOCK|(?:INVARIANT|LIVENESS):\S+", verdict)
            and row["tlc_verdict"] == ("LIVENESS" if verdict.startswith("LIVENESS:") else verdict),
            f"{name}: verdict mismatch")
    stats = [row[f"moon_{k}"] for k in ("distinct", "generated", "diam")]
    java = [row[f"tlc_{k}"] for k in ("distinct", "generated", "diam")]
    counters(stats, name)
    counters(java, name)
    require(stats == java, f"{name}: counter mismatch")
    length, loop = row["moon_witness_states"], row["moon_loop_start"]
    witness(verdict, length, loop, name)
    witness(verdict, row["tlc_trace_len"], row["tlc_loop_start"], name)
    require(type(row["trace_len"]) is int and row["trace_len"] == length + int(loop is not None),
            f"{name}: inconsistent closing state")
    graph = row["graph"]
    if name in COMPLETIONS:
        expected = list(COMPLETIONS[name])
        counters(row["completion"], name)
        require(row["completion"] == expected and re.fullmatch("[0-9a-f]{64}", row["itf_sha256"]),
                f"{name}: wrong exhaustive counts or ITF hash")
        graph_check(graph, expected, name)
    else:
        graph_check(graph, stats, name)
    if name in INDUSTRIAL:
        require((verdict, *stats, length, loop, graph and graph["edges"]) == INDUSTRIAL[name]
                and (length, loop) == (row["tlc_trace_len"], row["tlc_loop_start"]),
                f"{name}: industrial reference mismatch")
        if graph:
            require(graph["initial"] == (9 if name in ("industrial/MergeHistory", "industrial/MergeLegacy")
                                         else 1), f"{name}: industrial initial states")
    if name in T20:
        require((verdict, *stats, length, loop, graph and graph["edges"]) == T20[name],
                f"{name}: T20 reference mismatch")
    return dict(verdict=verdict, distinct=stats[0], generated=stats[1], depth=stats[2],
                witness_states=length, loop_start=loop, graph=graph)


def check_pcal(row):
    name = row["name"]
    algo, config = name.split("/")
    expected = EXPECTED_FAILURES.get((PCAL_ENTRIES[algo], config), "OK")
    java = "LIVENESS" if expected.startswith("LIVENESS:") else expected
    require(row["expected"] == row["moon_check"] == expected
            and all(row[k] == java for k in ("vendored_java", "fresh_java", "moon_translation_java")),
            f"{name}: PlusCal verdict mismatch")
    stats, traces = row["stats"], row["witnesses"]
    require(len(stats) == len(traces) == 4, f"{name}: missing translation run")
    for st, (length, anchor) in zip(stats, traces):
        counters(st, name)
        witness(expected, length, anchor, name)
        if not expected.startswith("INVARIANT:"):
            require(st == stats[0], f"{name}: PlusCal counter mismatch")
        elif length != traces[0][0]:
            raise ValueError(f"{name}: shortest safety witness mismatch")
    graph_check(row["graph"], stats[0], name)


def summarize_oracle(rows, pcal):
    exact, extra = verify_results(rows, pcal)
    pcal_graphs = {r["name"] for r in pcal if r["graph"] is not None}
    require(pcal_graphs == {n for n in case_ids("pluscal")
                             if n.startswith("2PCwithBTM/") or n == "ChangRoberts/MCChangRoberts"},
            "PlusCal graph coverage changed")
    for row in pcal:
        check_pcal(row)
    cases = {r["name"]: check_tla(r) for r in rows}
    upstream = [n for n in cases if n.startswith("upstream/")]
    # Stable across machines: exclude timings, paths and actual witness choices
    # for the six supplemental cases, retain counts and graphs everywhere else.
    stable = {n: dict(r) for n, r in cases.items()}
    for n in extra:
        if n in stable:
            for key in ("witness_states", "loop_start"):
                del stable[n][key]
    for row in pcal:
        name = "PlusCal/" + row["name"]
        stable[name] = {key: row[key] for key in ("expected", "graph", "stats", "witnesses")}
        if name in extra:
            stable[name].pop("witnesses")
            if row["expected"].startswith("INVARIANT:"):
                stable[name].pop("stats")
    legacy = {name: item for name, item in stable.items() if name not in INDUSTRIAL}
    baseline = hashlib.sha256(json.dumps(legacy, sort_keys=True).encode()).hexdigest()
    require(len(legacy) == 660 and baseline ==
            "e3e644eac44ed1c110a28ecaa69fd0b2a5613ac0535bdd1be6419ccd7bd90870",
            "frozen T20 semantic digest differs")
    return {
        "legacy_660_sha256": baseline,
        "industrial": {name: cases[name] for name in INDUSTRIAL},
        "exhaustive_counts": {r["name"]: r["completion"] for r in rows if r["name"] in COMPLETIONS},
        "semantic_sha256": hashlib.sha256(json.dumps(stable, sort_keys=True).encode()).hexdigest(),
        "total": len(rows) + len(pcal), "tla": len(rows), "pluscal": len(pcal),
        "pluscal_algorithms": len({r["name"].split("/")[0] for r in pcal}),
        "upstream_models": len({n.split(".")[0] for n in upstream}),
        "upstream_configs": len(upstream), "exact": exact,
        "semantic_counterexamples": len(extra), "semantic_cases": sorted(extra),
        "complete_graphs": {"tla": sum(r["graph"] is not None for r in rows),
                            "pluscal": len(pcal_graphs)},
        "finite_java_reference": ["upstream/MCCRDT.TwoNodes"],
        "t20": {name: cases[name] for name in T20},
    }


def replay(path, initial, edges, name):
    require(path and path[0] in initial, f"{name}: invalid initial valuation")
    for i, pair in enumerate(zip(path, path[1:]), 2):
        require(pair in edges, f"{name}: illegal transition to state {i}")


def confirm_witnesses(cases, binary):
    """Read both traces and re-export the three small verified graphs, without building."""
    for name, row in cases.items():
        n = row["witness_states"]
        if not n:
            continue
        file = OUT_DIR / witness_filename(name)
        data = load(file)
        native = data["native"]
        loop = row["loop_start"]
        require(data["name"] == name and len(native) == n + int(loop is not None),
                f"{name}: missing trace states")
        if loop is not None:
            require(native[loop - 1]["bindings"] == native[-1]["bindings"]
                    and f"State {n+1}: Stuttering" in data["tlc"], f"{name}: open loop")
        # The exported Java text starts immediately after the State 1 marker.
        blocks = re.findall(r"^State (\d+): <[^>\n]*>\n(.*?)(?=\n\n)",
                            "State 1:" + data["tlc"], flags=re.DOTALL | re.MULTILINE)
        require([int(index) for index, _ in blocks] == list(range(1, n+1)),
                f"{name}: missing TLC witness")
        java = [valuation(block) for _, block in blocks]
        moon = [tuple(sorted((b["name"], value_key(b["value"])) for b in step["bindings"]))
                for step in native[:n]]
        require(moon[-1] == java[-1], f"{name}: different failure states")
        # Falsy1 is a deliberate reachability probe. Recheck its prefix on
        # the graph with that extra stop condition removed.
        full = name.removesuffix(".ReachDone")
        module, _, config = full.split("/")[1].partition(".")
        tla = UPSTREAM_DIR / module / f"{module}.tla"
        reference = cases[full]
        result, _ = run_moon_tla(binary, tla, tla.with_name(f"{config or module}.cfg"),
                                 graph_nodes=reference["distinct"])
        require(normalize_moon_verdict(result) == reference["verdict"], f"{name}: graph verdict")
        nodes = {r["id"]: valuation(r["detail"]) for r in result["graph_nodes"]}
        starts = {nodes[r["id"]] for r in result["graph_nodes"] if r["is_init"]}
        edges = {(nodes[r["from"]], nodes[r["to"]]) for r in result["graph_edges"]}
        require(reference["graph"] == dict(states=len(set(nodes.values())), initial=len(starts),
                                            edges=len(edges)), f"{name}: incomplete replay graph")
        for trace in (moon, java):
            replay(trace, starts, edges, name)
        if loop is not None:
            require(loop == n and all(dst == moon[-1] for src, dst in edges if src == moon[-1]),
                    f"{name}: terminal stutter is not fair")
        if row["verdict"] == "DEADLOCK":
            require(not any(src == moon[-1] for src, _ in edges), f"{name}: successor exists")
        row["replay_graph"] = full
        row["different_steps"] = [i+1 for i in range(n) if moon[i] != java[i]]
        row["witness_sha256"] = digest(file)


def summarize_bench(data, *, industrial=False):
    repeats, samples = data["repeats"], data["samples"]
    require(type(repeats) is int and repeats == 5, "expected five cold rounds")
    baseline = data["baseline_sha256"]
    if baseline is not None:
        require(re.fullmatch("[0-9a-f]{64}", baseline)
                and baseline != data["environment"]["binary_sha256"], "invalid baseline")
    with tempfile.TemporaryDirectory() as tmp:
        matrix = list(industrial_workloads() if industrial else workloads(Path(tmp), extended=True))
    require(set(samples) == {case[0] for case in matrix}, "incomplete liveness matrix")
    summary = {}
    for name, _, _, stats, failure in matrix:
        engines = ["Native", "TLC-1", "TLC-4"]
        if baseline:
            engines.insert(0, "Baseline")
        order = engines
        groups = {label: [] for label in engines}
        require(len(samples[name]) == repeats * len(engines), f"{name}: missing samples")
        expected_loop = list(failure[1:]) if failure else [0, None]
        verdict = "LIVENESS:" + failure[0] if failure else "OK"
        for i in range(repeats):
            for k, label in enumerate(order):
                r = samples[name][i * len(order) + k]
                count = 4 if label == "TLC-4" else 1
                expected = "LIVENESS" if failure and label.startswith("TLC") else verdict
                require(r["engine"] == label and type(r["round"]) is int and r["round"] == i+1
                        and type(r["workers"]) is int and r["workers"] == count,
                        f"{name}: wrong engine, worker count or rotation")
                counters(r["counts"], name)
                witness(verdict, *r["witness"], name)
                match = benchmark_counts_match(r["counts"], stats, parallel_industrial=industrial and count == 4)
                require(r["verdict"] == expected and match
                        and r["witness"] == expected_loop, f"{name}: benchmark parity")
                require(all(type(r[key]) in (int, float) and math.isfinite(r[key]) and r[key] > 0
                            for key in ("ms", "peak_mib")), f"{name}: invalid measurement")
                groups[label].append(r)
            order = order[1:] + order[:1]
        medians = {k: {field: median(r[field] for r in group) for field in ("ms", "peak_mib")}
                   for k, group in groups.items()}
        summary[name] = {
            "verdict": verdict, "counts": list(stats), "witness": expected_loop,
            "medians": {k: {"ms": round(m["ms"], 3), "peak_mib": round(m["peak_mib"], 3),
                            "time_over_native": round(m["ms"] / medians["Native"]["ms"], 4)}
                        for k, m in medians.items()},
        }
        if industrial:
            summary[name]["tlc_4_depths"] = [r["counts"][2] for r in groups["TLC-4"]]
    return {"rounds": repeats, "processes": sum(map(len, samples.values())),
            "baseline_sha256": baseline, "platform": data["platform"],
            "processor": data["processor"], "logical_cpus": data["logical_cpus"],
            "workloads": summary}


def verify_industrial_scan(scan, env):
    require(scan["binary_sha256"] == env["binary_sha256"], "stale industrial scan")
    cases = scan["cases"]
    require(len(cases) == len(INDUSTRIAL) and {r["name"] for r in cases} == INDUSTRIAL.keys(),
            "industrial lint inventory differs")
    require(all(r["verdict"] == INDUSTRIAL[r["name"]][0] and r["diagnostics"] == [] for r in cases)
            and scan["archived"] == [] and scan["library"] == [], "industrial diagnostics changed")


def industrial_evidence(rows, binary, env):
    by_name = {r["name"]: r for r in rows if r["name"] in INDUSTRIAL}
    hashes = {}
    for name, tla, cfg, _ in industrial_cases():
        if name in COMPLETIONS:
            itf = OUT_DIR / itf_filename(name)
            hashes[name] = digest(itf)
            require(hashes[name] == by_name[name]["itf_sha256"], f"{name}: ITF changed")
            replay_industrial(binary, tla, cfg, itf, name)
    scan = load(OUT_DIR / "industrial-lint.json")
    verify_industrial_scan(scan, env)
    data = load(OUT_DIR / "industrial-bench.json")
    require(data["environment"] == env and data["benchmark_sha256"] == digest(DEMO / "benchmark_liveness.py")
            and data["runner_sha256"] == digest(DEMO / "benchmark.py"), "stale industrial benchmark")
    summary = summarize_bench(data, industrial=True)
    times = {name: round(row["tlc_ms"] + row.get("completion_tlc_ms", 0), 3)
             for name, row in by_name.items()}
    return dict(itf_sha256=hashes, lint=scan, benchmark=summary, samples=data["samples"],
                oracle_java_ms=times, total_java_ms=round(sum(times.values()), 3))


def verify_industrial_record(recorded, env):
    verify_industrial_scan(recorded["lint"], env)
    summary = recorded["benchmark"]
    verify_recorded_matrix(summary)
    raw = {**summary, "environment": env, "repeats": summary["rounds"], "samples": recorded["samples"]}
    require(summarize_bench(raw, industrial=True) == summary, "industrial benchmark medians differ")
    hashes = recorded["itf_sha256"]
    require(hashes.keys() == COMPLETIONS.keys()
            and all(re.fullmatch("[0-9a-f]{64}", h) for h in hashes.values()),
            "industrial witness inventory differs")
    times = recorded["oracle_java_ms"]
    require(times.keys() == INDUSTRIAL.keys()
            and all(type(v) in (float, int) and math.isfinite(v) and v > 0 for v in times.values())
            and round(sum(times.values()), 3) == recorded["total_java_ms"],
            "industrial oracle timing differs")


BASE_REVISION = "827014da2b8e0a6ae189f108b0d0f99a6cf912f0"
ABLATION = DEMO / "t22_ablation.json"


def summarize_ablation(data):
    """Recompute the historical controlled experiment from the checked-in samples."""
    labels = ["T21", "A", "B", "C"]
    hashes = data["binaries"]
    require(data["stages"].keys() == set(labels[1:])
            and all(isinstance(v, str) and v.strip() for v in data["stages"].values()),
            "missing ablation stages")
    profile = data["profile"]
    require(profile.keys() == {"KafkaOffload", "LedgerChaining"}, "missing profile")
    for row in profile.values():
        require(type(row["samples"]) is int and row["samples"] > 0 and
                row["frames"].keys() == {"eval", "locals", "membership", "call", "except", "lookup",
                                         "normalize", "fingerprint", "index", "invariants", "atomic",
                                         "compiled", "allocation"} and
                all(type(n) is int and 0 <= n <= row["samples"] for n in row["frames"].values()),
                "invalid profile samples")
    require(data["baseline_commit"] == BASE_REVISION and hashes.keys() == set(labels)
            and len(set(hashes.values())) == len(labels)
            and all(re.fullmatch("[0-9a-f]{64}", h) for h in hashes.values()),
            "wrong ablation binaries")
    with tempfile.TemporaryDirectory() as tmp:
        matrix = {name: list(stats) for name, _, _, stats, _ in
                  [*industrial_workloads(), *workloads(Path(tmp))]
                  if name in {"industrial/KafkaOffload", "industrial/LedgerChaining",
                              "FLASH N2D3", "GermanData N2D3"}}
    require(matrix.keys() == data["samples"].keys(), "incomplete ablation")
    medians = {}
    for name, stats in matrix.items():
        runs = data["samples"][name]
        require(len(runs) == 3 * len(labels), f"{name}: missing ablation run")
        groups = {key: [] for key in labels}
        for i, row in enumerate(runs):
            r, offset = divmod(i, len(labels))
            label = labels[(offset + r) % len(labels)]
            counters(row["counts"], name)
            require(row["engine"] == label and type(row["round"]) is int and row["round"] == r + 1
                    and row["counts"] == stats and row["verdict"] == "OK" and row["witness"] == [0, None]
                    and type(row["workers"]) is int and row["workers"] == 1
                    and all(type(row[k]) in (float, int) and math.isfinite(row[k]) and row[k] > 0
                            for k in ("ms", "peak_mib")), f"{name}: invalid ablation run")
            groups[label].append(row["ms"])
        medians[name] = {k: round(median(v), 3) for k, v in groups.items()}
    return dict(baseline_commit=BASE_REVISION, binaries=hashes, rounds=3, medians_ms=medians,
                stages=data["stages"], profile=profile)


def verify_pair(live, industrial):
    require(live["baseline_sha256"] is not None, "both matrices require a Native baseline")
    for field in ("platform", "processor", "logical_cpus", "baseline_sha256"):
        require(live[field] == industrial[field], f"matrix {field} differs")


def assemble(archive):
    evidence = load(OUT_DIR / "oracle-evidence.json")
    files = {name: digest(OUT_DIR / name) for name in ORACLE_FILES}
    require(files == evidence["files"], "oracle result hashes differ")
    env = evidence["environment"]
    jar = CACHE_DIR / "tla2tools.jar"
    require(is_official_jar(jar) and digest(jar) == env["jar_sha256"] and env["tlc"] == "v1.7.4",
            "wrong TLC jar")
    require(env["inputs_sha256"] == inputs() and env["moon"] == version("moon", "version")
            and env["moonc"] == version("moonc", "-v")
            and env["java"] == version("java", "-version"), "stale oracle environment")
    benchmark = load(OUT_DIR / "liveness.json")
    require(benchmark["environment"] == env, "benchmark and oracle used different builds")
    require(benchmark["benchmark_sha256"] == digest(DEMO / "benchmark_liveness.py")
            and benchmark["runner_sha256"] == digest(DEMO / "benchmark.py"), "stale benchmark script")
    audit = load(OUT_DIR / "upstream-audit.json")
    require(audit == audit_upstream.audit(archive), "audit does not match the pinned archive")
    results = summarize_oracle(*(load(OUT_DIR / name) for name in ORACLE_FILES))
    binary = built_binary(ROOT / "_build/native/release/build/cmd/main")
    require(digest(binary) == env["binary_sha256"], "native executable changed after oracle")
    confirm_witnesses(results["t20"], binary)
    industrial = industrial_evidence(load(OUT_DIR / ORACLE_FILES[0]), binary, env)
    verify_industrial_record(industrial, env)
    files.update({name: digest(OUT_DIR / name) for name in
                  ("oracle-evidence.json", "liveness.json", "upstream-audit.json",
                   "industrial-bench.json", "industrial-lint.json")})
    live = summarize_bench(benchmark)
    verify_pair(live, industrial["benchmark"])
    files[ABLATION.name] = digest(ABLATION)
    return {"schema": 3, "industrial": industrial, "environment": {**env, "tlc_jar_sha1": TLC_SHA1},
            "artifact_sha256": files, "oracle": results, "liveness": live,
            "liveness_samples": benchmark["samples"], "ablation": summarize_ablation(load(ABLATION)),
            "upstream": audit}


def verify_recorded_matrix(saved):
    """Check the shape and ratios of a published run even on different hardware."""
    require(type(saved["rounds"]) is int and saved["rounds"] == 5, "wrong round count")
    require(type(saved["logical_cpus"]) is int and saved["logical_cpus"] > 0,
            "invalid hardware description")
    processes = 0
    for name, row in saved["workloads"].items():
        medians = row["medians"]
        expected = {"Native", "TLC-1", "TLC-4"}
        if saved["baseline_sha256"]:
            expected.add("Baseline")
        require(expected == medians.keys(), f"{name}: missing engine")
        processes += len(expected) * saved["rounds"]
        for cell in medians.values():
            require(all(type(cell[k]) in (int, float) and math.isfinite(cell[k]) and cell[k] > 0
                        for k in ("ms", "peak_mib", "time_over_native")), f"{name}: invalid median")
        for cell in medians.values():
            # Reported milliseconds and ratios have 3 and 4 decimal places.
            ratio = cell["time_over_native"]
            error = abs(cell["ms"] - ratio * medians["Native"]["ms"])
            require(error <= .0005 * (1 + ratio) + .00005 * medians["Native"]["ms"],
                    f"{name}: inconsistent speed ratio")
    require(saved["processes"] == processes, "wrong process total")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, default=audit_upstream.DEFAULT_ARCHIVE)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--compare", action="store_true", help="compare independent rerun semantics")
    mode.add_argument("--staged", action="store_true",
                      help="preflight the indexed source tree before the first source commit")
    mode.add_argument("--check", action="store_true", help="recompute from the same local evidence")
    args = parser.parse_args()
    require(__debug__, "run with Python assertions enabled")
    current = version("git", "rev-parse", "HEAD")
    report = assemble(args.archive)
    verify_recorded_matrix(report["liveness"])
    if args.compare:
        saved = load(RECEIPT)
        verify_recorded_matrix(saved["liveness"])
        verify_pair(saved["liveness"], saved["industrial"]["benchmark"])
        raw = {**saved["liveness"], "environment": saved["environment"],
               "repeats": saved["liveness"]["rounds"], "samples": saved["liveness_samples"]}
        require(summarize_bench(raw) == saved["liveness"], "liveness benchmark medians differ")
        # Local --check binds raw file bytes. Independent checkouts can
        # normalize line endings, so compare the recomputed summary here.
        require(saved["ablation"] == report["ablation"], "ablation evidence differs")
        for data in (report, saved):
            for row in data["oracle"]["t20"].values():
                row.pop("witness_sha256", None)
                row.pop("different_steps", None)
        require(saved["schema"] == report["schema"] and saved["oracle"] == report["oracle"],
                "independent oracle result differs")
        for key in ("licenses", "revision", "counts"):
            require(saved["upstream"][key] == report["upstream"][key], f"upstream {key} differs")
        require(saved["upstream"]["industrial"]["sources"] == report["upstream"]["industrial"]["sources"],
                "industrial sources differ")
        verify_industrial_record(saved["industrial"], saved["environment"])
        require(saved["upstream"]["industrial"]["counts"] == report["upstream"]["industrial"]["counts"],
                "industrial inventory differs")
        for key in ("tlc", "jar_sha256"):
            require(saved["environment"][key] == report["environment"][key], f"{key} differs")
        expected = saved["liveness"]["workloads"]
        actual = report["liveness"]["workloads"]
        require(expected.keys() == actual.keys() and saved["liveness"]["rounds"] == 5,
                "benchmark inventory changed")
        for name in actual:
            for key in ("counts", "witness", "verdict"):
                require(expected[name][key] == actual[name][key], f"{name}: {key} differs")
        print("REPRODUCED", report["oracle"]["semantic_sha256"])
        return
    candidate = None
    if args.check:
        saved = load(RECEIPT)
        candidate = saved.get("staged_tree")
        source = saved["commit"]
        # A fast-forward or detached checkout preserves the original provenance.
        branch = saved["branch"]
        require(isinstance(branch, str) and branch.strip(), "missing source branch")
        require(re.fullmatch("[0-9a-f]{40}", source), "invalid source revision")
        subprocess.run(["git", "merge-base", "--is-ancestor", source, current], cwd=ROOT, check=True)
        stamp = saved["generated_at"]
        require(datetime.fromisoformat(stamp).tzinfo == timezone.utc, "expected UTC timestamp")
    else:
        branch = version("git", "rev-parse", "--abbrev-ref", "HEAD")
        source = current
        stamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
    if args.staged or candidate is not None:
        # A preflight receipt lives only in the working tree. Bind its source
        # to the entire index and require the recorded base to remain HEAD.
        tree = version("git", "write-tree")
        require(current == source and (args.staged or candidate == tree), "staged tree changed")
        report["staged_tree"] = tree
        candidate = tree
    # The checked-in receipt necessarily follows the source commit. Permit
    # changes to the review prose and receipt only, never to measured code.
    paths = ["*.mbt", "moon.mod", "moon.pkg", "cmd", "demo", "NOTICE", "docs/NOTICE",
             "THIRD_PARTY_NOTICES.md"]
    subprocess.run(["git", "diff", "--quiet", candidate or source, "--", *paths], cwd=ROOT, check=True)
    require(not subprocess.check_output(["git", "ls-files", "--others", "--exclude-standard",
                                         "--", *paths], cwd=ROOT), "untracked verification inputs")
    report.update(branch=branch, commit=source, generated_at=stamp)
    payload = json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n"
    if args.check:
        require(RECEIPT.read_text(encoding="utf-8") == payload, "receipt differs from local evidence")
    else:
        RECEIPT.write_text(payload, encoding="utf-8")
    print(f"RECEIPT_OK {source} {report['oracle']['total']} configurations, "
          f"{report['liveness']['processes']} liveness processes, "
          f"{report.get('industrial', {}).get('benchmark', {}).get('processes', 0)} industrial processes")


if __name__ == "__main__":
    main()
