"""Three-way translation oracle, including the checked-in Java baseline."""
from concurrent.futures import ThreadPoolExecutor
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

from verify_graph import verify_graph
from oracle_manifest import case_ids, require_cases


# (TLC entry module, module containing the verbatim PlusCal algorithm)
PLUSCAL_MODELS = (
    ("MCChangRoberts", "ChangRoberts"),
    ("DijkstraMutex", "DijkstraMutex"),
    ("DiningPhilosophersPCal", "DiningPhilosophersPCal"),
    ("QueensPluscal", "QueensPluscal"),
    ("MCEcho", "Echo"),
    ("EWD687aPlusCal", "EWD687aPlusCal"),
    ("2PCwithBTM", "2PCwithBTM"),
    ("Slush", "Slush"),
    ("MCBinarySearch", "BinarySearch"),
    ("MCReachable", "Reachable"),
    ("MCParReach", "ParReach"),
)
EXPECTED_FAILURES = {
    **{("MCChangRoberts", tag): "LIVENESS:Termination"
       for tag in ("Termination", "Termination4", "Termination5")},
    ("QueensPluscal", "NoSolutions"): "INVARIANT:NoSolutions",
    ("QueensPluscal", "UnfairTermination"): "LIVENESS:Termination",
}
TRANSLATION_REGION = re.compile(
    r"^[ \t]*\\\*+[ \t]*BEGIN TRANSLATION\b[^\n]*\n"
    r".*?^[ \t]*\\\*+[ \t]*END TRANSLATION\b[^\n]*(?:\n|$)",
    re.MULTILINE | re.DOTALL,
)


def pluscal_cases(upstream, shard=None):
    cases = [(entry, algorithm, sorted((upstream / entry).glob("*.cfg")))
             for entry, algorithm in PLUSCAL_MODELS]
    require_cases("pluscal", (f"{algorithm}/{cfg.stem}"
                              for _, algorithm, configs in cases for cfg in configs))
    if shard is None:
        return cases
    selected = case_ids("pluscal", shard)
    batches = []
    for entry, algorithm, configs in cases:
        subset = [cfg for cfg in configs if f"{algorithm}/{cfg.stem}" in selected]
        if subset:
            batches.append((entry, algorithm, subset))
    return batches


def strip_pluscal_translation(source: str) -> str:
    stripped, count = TRANSLATION_REGION.subn("", source)
    if count != 1:
        raise ValueError(f"Expected one upstream translation region, found {count}")
    return stripped


def compile_pluscal(command: list[str], directory: Path) -> None:
    result = subprocess.run(
        command, cwd=directory, capture_output=True, text=True, encoding="utf-8",
    )
    if result.returncode:
        raise RuntimeError(f"{' '.join(command)} failed:\n{result.stdout}{result.stderr}")


def verify_pluscal(bin_path, jar, upstream, *, run_java, run_moon, normalize_moon, shard=None, jobs=1):
    def batch(case):
        entry, algorithm, configs = case
        rows = []
        vendor = upstream / entry
        with tempfile.TemporaryDirectory(prefix="moon-pcal-oracle-") as temporary:
            root = Path(temporary)
            stages = {name: root / name for name in ("java", "moon", "raw")}
            filename = f"{algorithm}.tla"
            raw = strip_pluscal_translation((vendor / filename).read_text(encoding="utf-8"))
            for directory in stages.values():
                directory.mkdir()
                for module in vendor.glob("*.tla"):
                    shutil.copyfile(module, directory / module.name)
                (directory / filename).write_text(raw, encoding="utf-8")

            java_src = stages["java"] / filename
            compile_pluscal(
                ["java", "-Dfile.encoding=UTF-8", "-cp", str(jar), "pcal.trans", "-nocfg", java_src.name],
                java_src.parent,
            )
            moon_src = stages["moon"] / filename
            compile_pluscal([str(bin_path), "translate", str(moon_src), "--out", str(moon_src)], moon_src.parent)
            for compiled in (java_src, moon_src):
                strip_pluscal_translation(compiled.read_text(encoding="utf-8"))

            for cfg in configs:
                name = f"{algorithm}/{cfg.stem}"
                source = f"{entry}.tla"
                for directory in stages.values():
                    shutil.copyfile(cfg, directory / cfg.name)
                dump_graph = (algorithm == "ChangRoberts" and cfg.stem == entry) or algorithm == "2PCwithBTM"
                graphs = [root / f"{label}.dot" for label in ("vendored", "official", "compiled")]
                original, _ = run_java(jar, vendor / source, cfg, graph_path=graphs[0] if dump_graph else None)
                official, _ = run_java(
                    jar, stages["java"] / source, stages["java"] / cfg.name,
                    graph_path=graphs[1] if dump_graph else None,
                )
                compiled, _ = run_java(
                    jar, stages["moon"] / source, stages["moon"] / cfg.name,
                    graph_path=graphs[2] if dump_graph else None,
                )
                # Check --pluscal on raw source. Wrapper modules enter through
                # the translated dependency that the native CLI produced.
                moon_stage = stages["raw"] if entry == algorithm else stages["moon"]
                checked, _ = run_moon(
                    bin_path, moon_stage / source, moon_stage / cfg.name,
                    pluscal=entry == algorithm, graph_nodes=original["distinct_states"] if dump_graph else 80,
                )
                graph = None
                if dump_graph:
                    for path in graphs:
                        graph = verify_graph(checked, path, name + "/" + path.stem)
                expected = EXPECTED_FAILURES.get((entry, cfg.stem), "OK")
                java_verdict = "LIVENESS" if expected.startswith("LIVENESS:") else expected
                moon_verdict = normalize_moon(checked)
                for label, actual, target in (
                    ("vendored Java", original["verdict"], java_verdict),
                    ("fresh pcal.trans + Java", official["verdict"], java_verdict),
                    ("moon translate + Java", compiled["verdict"], java_verdict),
                    ("moon translate + moon check", moon_verdict, expected),
                ):
                    if actual != target:
                        raise AssertionError(f"[{name}] {label}: expected {target}, got {actual}")
                stats = [
                    [result[key] for key in ("distinct_states", "states_generated", "diameter")]
                    for result in (original, official, compiled, checked)
                ]
                if not expected.startswith("INVARIANT:") and any(value != stats[0] for value in stats):
                    raise AssertionError(f"[{name}] search counter mismatch: {stats}")
                witnesses = [
                    [result["trace_len"], result["loop_start"]]
                    for result in (original, official, compiled)
                ]
                loop = checked.get("lasso_loop_start")
                witnesses.append([len(checked["trace"]) - int(loop is not None), loop])
                if expected.startswith("LIVENESS:"):
                    if not all(length > 0 and anchor and anchor <= length for length, anchor in witnesses):
                        raise AssertionError(f"[{name}] missing or malformed lasso: {witnesses}")
                elif expected != "OK" and any(length != witnesses[0][0] for length, _ in witnesses):
                    raise AssertionError(f"[{name}] shortest safety witness mismatch: {witnesses}")
                rows.append({
                    "name": name, "expected": expected,
                    "vendored_java": original["verdict"], "fresh_java": official["verdict"],
                    "moon_translation_java": compiled["verdict"], "moon_check": moon_verdict,
                    "stats": stats, "witnesses": witnesses, "graph": graph,
                })
                print(
                    f"PLUSCAL_OK {name:48s} verdict={expected:25s} "
                    f"stats={stats[2]}/{stats[3]} witnesses={witnesses[2]}/{witnesses[3]}"
                )
                if graph:
                    print(f"PLUSCAL_GRAPH_OK {name} {graph}")
        return rows

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        rows = [row for group in pool.map(batch, pluscal_cases(upstream, shard)) for row in group]
    require_cases("pluscal", (row["name"] for row in rows), shard)
    return rows


def pluscal_report(rows: list[dict]) -> str:
    graph_summaries = []
    md = [
        f"## PlusCal differential oracle ({len(rows)}/{len(rows)} configurations)",
        "",
        "The four runs are vendored translation + Java TLC, fresh pcal.trans + Java TLC, "
        "fresh MoonBit translation + Java TLC, and fresh MoonBit translation + moon-tla. "
        "Counters are distinct/generated/depth. Witnesses report state count and, for a lasso, its loop anchor.",
        "",
        "| Model / config | Vendored Java | pcal.trans + Java | MoonBit + Java | MoonBit + moon-tla | Counters (in run order) | Witnesses (in run order) |",
        "| --- | --- | --- | --- | --- | --- | --- |",
    ]
    for row in rows:
        counts = [" / ".join(map(str, stats)) for stats in row["stats"]]
        witnesses = [f"{n} @ {anchor}" if anchor else str(n) for n, anchor in row["witnesses"]]
        md.append(
            f"| {row['name']} | {row['vendored_java']} | {row['fresh_java']} | "
            f"{row['moon_translation_java']} | {row['moon_check']} | "
            f"{'; '.join(counts)} | {'; '.join(witnesses)} |"
        )
        if row["graph"]:
            graph = row["graph"]
            graph_summaries.append(
                f"{row['name']} matched all {graph['states']} state valuations, "
                f"{graph['initial']} initial states and {graph['edges']} distinct directed edges."
            )
    md.extend(["", *graph_summaries])
    return "\n".join(md) + "\n"
