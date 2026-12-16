"""Deterministic expression and finite-state differential tests against TLC 1.7.4."""

import argparse
import json
import random
import re
import shutil
import tempfile
from collections import Counter
from pathlib import Path

from verify_pcal import compile_pluscal
from verify_graph import state_key, tlc_graph
from verify_tlc import OUT_DIR, ensure_tlc_jar, find_moon_tla_bin, normalize_moon_verdict, run_java_tlc, run_moon_tla


SEED = 0x4D4F4F4E
EXPRESSION_COUNT = 324
MACHINE_COUNT = 144
FAMILIES = (
    "division", "sets", "except", "case", "let", "quantifiers",
    "sequence-record", "bags", "recursive-function",
)
MACHINE_FAMILIES = (
    "safety", "constraint", "unsafe", "pluscal-deterministic",
    "pluscal-choice", "prime-bound", "action-ltl", "composition",
)
COUNTERS = ("distinct_states", "states_generated", "diameter")


def expression(case_seed, family):
    rng = random.Random(case_seed)
    a, b, c, n = rng.randint(4, 35), rng.randint(2, 9), rng.randint(1, 9), rng.randint(2, 8)
    values = {
        "division": fr"(((-{a}) \div {b}) + ((-{c}) % {b})) \div {c} + ((-{a}) % {c})",
        "sets": fr"Cardinality({{(j * {c}) % {b} : j \in {{k \in 0..{a} : k % {b} < {c}}}}})",
        "except": fr"LET f == [i, j \in 1..{n} |-> [a |-> i + j]] IN "
                  fr"[f EXCEPT ![1, 2].a = @ + {c}, ![2, 1].a = @ * {b}][1, 2].a",
        "case": fr"CASE {a} < {b} -> -{a} [] {c} % 2 = 0 -> {a} * {b} [] OTHER -> -{c}",
        "let": fr"LET Add(x, y) == x + y F(z) == LET k == z % {b} IN Add(k, {c}) IN F({a})",
        "quantifiers": fr"IF \A i \in 1..{n} : \E j \in 0..{a} : j = (i + {b}) % {c} "
                       fr"THEN CHOOSE k \in 1..{n} : k = {n} ELSE -{n}",
        "sequence-record": fr"LET s == [i \in 1..{n} |-> i + {a}] "
                           fr"r == [items |-> [s EXCEPT ![{n}] = @ * {b}]] "
                           fr"IN Len(r.items) + r.items[{n}] + Cardinality(DOMAIN r.items)",
        "bags": fr'LET Add(p, q) == p \oplus q B == Add(SetToBag({{1, {n}}}), SetToBag({{1, {n + 1}}})) '
                fr'IN BagCardinality(B \ominus SetToBag({{{n}}})) * {c} + CopiesIn(1, B)',
        "recursive-function": fr"LET F[k \in 0..{n}] == IF k = 0 THEN {c} ELSE k + F[k - 1] IN F[{n}]",
    }
    return values[family]


def write_expression_batch(directory, cases):
    branches = "\n        [] ".join(f"caseId = {i} -> ({expr})" for i, (_, _, expr) in enumerate(cases, 1))
    source = (
        "---- MODULE FuzzExpr ----\nEXTENDS Integers, FiniteSets, Sequences, Bags\n"
        f"VARIABLES caseId, v\nValue == CASE {branches}\n"
        f"Init == caseId \\in 1..{len(cases)} /\\ v = Value\nNext == UNCHANGED <<caseId, v>>\n====\n"
    )
    return write_model(directory, "FuzzExpr", source, "INIT Init\nNEXT Next\n")


def write_model(directory, name, source, config):
    directory.mkdir(parents=True, exist_ok=True)
    tla = directory / f"{name}.tla"
    cfg = tla.with_suffix(".cfg")
    tla.write_text(source, encoding="utf-8")
    cfg.write_text(config, encoding="utf-8")
    return tla, cfg


def moon_graph(result):
    nodes = {node["id"]: state_key(node["detail"]) for node in result["graph_nodes"]}
    assert len(nodes) == result["distinct_states"], "MoonBit graph export is truncated"
    initial = {nodes[node["id"]] for node in result["graph_nodes"] if node["is_init"]}
    edges = {(nodes[e["from"]], nodes[e["to"]]) for e in result["graph_edges"]}
    return set(nodes.values()), initial, edges


def check_expressions(moon, jar, directory, cases):
    tla, cfg = write_expression_batch(directory, cases)
    dot = tla.with_suffix(".dot")
    java, _ = run_java_tlc(jar, tla, cfg, graph_path=dot)
    actual, _ = run_moon_tla(moon, tla, cfg, graph_nodes=len(cases) + 1)
    assert normalize_moon_verdict(actual) == java["verdict"] == "OK"

    def values(graph):
        return {int(i): int(v) for state in graph[0]
                for i, v in [re.fullmatch(r"caseId = (-?\d+) v = (-?\d+)", " ".join(state)).groups()]}

    expected = values(tlc_graph(dot))
    found = values(moon_graph(actual))
    assert len(expected) == len(cases), (len(expected), len(cases))
    assert found == expected, f"TLC={expected}; moon-tla={found}"
    return [found[i] for i in range(1, len(cases) + 1)]


def machine(case_seed, kind):
    rng = random.Random(case_seed)
    n = rng.randint(3, 8)
    base = r"""---- MODULE FuzzMachine ----
EXTENDS Integers, Sequences, TLC
"""
    if kind == "action-ltl":
        progresses = rng.choice((True, False))
        fair = r" /\ WF_x(Advance)" if progresses else ""
        spec = base + fr"""
VARIABLE x
Init == x = 0
Advance == x' = (x + 1) % {n}
Next == {"Advance" if progresses else "UNCHANGED x"}
Spec == Init /\ [][Next]_x{fair}
Recurring == []<><<Advance>>_x
====
"""
        return spec, "SPECIFICATION Spec\nPROPERTY Recurring\n", spec
    if kind == "composition":
        a, b = rng.randint(1, n - 1), rng.randint(1, n - 1)
        spec = base + fr"""
VARIABLES x, y
Init == x = 0 /\ y = 0
First == x' = (x + {a}) % {n} /\ UNCHANGED y
Second == x' = (x + {b}) % {n} /\ y' = (y + x) % {n}
Next == First \cdot Second
Safe == x \in 0..{n - 1} /\ y \in 0..{n - 1}
====
"""
        # The pinned release parses \cdot but cannot execute it. Compare to
        # the finite relation over the same intermediate valuations.
        reference = fr"""Next == \E mid \in 0..{n - 1} :
    /\ mid = (x + {a}) % {n}
    /\ x' = (mid + {b}) % {n}
    /\ y' = (y + mid) % {n}"""
        oracle = spec.replace(r"Next == First \cdot Second", reference)
        return spec, "INIT Init\nNEXT Next\nINVARIANT Safe\n", oracle
    if kind.startswith("pluscal"):
        update = (
            f"x := (x + {rng.randint(1, n - 1)}) % {n}"
            if kind == "pluscal-deterministic" else
            fr"with (d \in 1..2) {{ x := (x + d) % {n}; }}"
        )
        spec = base + fr"""
(* --algorithm Counter {{
variables x = 0, i = 0;
{{
loop: while (i < {n}) {{
  {update};
  i := i + 1;
}};
}}
}} *)
Safe == x \in 0..{n - 1} /\ i \in 0..{n}
Bound == i <= {n - (kind == 'pluscal-choice')}
====
"""
    elif kind == "prime-bound":
        spec = base + fr"""
VARIABLES x, y
Ready == x >= {n}
Init == x = 0 /\ y = FALSE
Next == x' = {n} /\ y' \in {{FALSE, Ready'}}
Safe == y => Ready
====
"""
    else:
        jumps = rng.sample(range(1, n), 2)
        spec = base + fr"""
VARIABLES x, y
Init == x \in 0..{rng.randrange(2)} /\ y = 0
Next == \/ /\ x' = (x + {jumps[0]}) % {n}
           /\ y' = y
        \/ /\ x' = x
           /\ y' = (y + {jumps[1]}) % {n}
Safe == x \in 0..{n - 1} /\ y \in 0..{n - 1}
Bound == x + y <= {n + rng.randrange(n - 1)}
====
"""
        if kind == "unsafe":
            spec = base + fr"""
VARIABLE x
Init == x = 0
Next == x' = (x + 1) % {n}
Safe == x # {n - 1}
====
"""
    config = ("SPECIFICATION Spec\n" if kind.startswith("pluscal") else "INIT Init\nNEXT Next\n")
    config += "INVARIANT Safe\nCHECK_DEADLOCK FALSE\n"
    if kind in ("constraint", "pluscal-choice"):
        config += "CONSTRAINT Bound\n"
    return spec, config, spec


def check_machine(moon, jar, directory, spec, config, java_source, kind):
    tla, cfg = write_model(directory / "moon", "FuzzMachine", spec, config)
    java_tla, java_cfg = write_model(directory / "java", "FuzzMachine", java_source, config)
    pluscal = kind.startswith("pluscal")
    if pluscal:
        compile_pluscal(
            ["java", "-cp", str(jar), "pcal.trans", "-nocfg", str(java_tla)],
            java_tla.parent,
        )
    dot = java_tla.with_suffix(".dot")
    oracle, _ = run_java_tlc(jar, java_tla, java_cfg, graph_path=dot)
    actual, _ = run_moon_tla(moon, tla, cfg, graph_nodes=512, pluscal=pluscal)
    verdict = normalize_moon_verdict(actual)
    expected_verdict = "LIVENESS" if verdict == "LIVENESS:Recurring" else verdict
    assert expected_verdict == oracle["verdict"], f"TLC={oracle['verdict']}; moon-tla={verdict}"
    if verdict == "LIVENESS:Recurring":
        loop = actual["lasso_loop_start"]
        assert loop == oracle["loop_start"] == 1
        assert len(actual["trace"]) == 2 and oracle["trace_len"] == 1
        assert all(step["bindings"][0]["value"] == "0" for step in actual["trace"])
        assert actual["trace"][-1]["action"] in ("Stuttering", "Action", "Next")
    elif verdict == "OK":
        expected = tlc_graph(dot)
        result = moon_graph(actual)
        assert result == expected, f"TLC/moon graph sizes {tuple(map(len, expected))}/{tuple(map(len, result))}"
    else:
        assert len(actual["trace"]) == oracle["trace_len"], "shortest counterexample differs"
        java_trace = [int(value) for value in re.findall(r"^x = (-?\d+)$", oracle["raw"], re.M)]
        assert [int(step["bindings"][0]["value"]) for step in actual["trace"]] == java_trace
    for key in COUNTERS:
        if oracle[key] != -1:
            assert actual[key] == oracle[key], f"{key}: TLC={oracle[key]}; moon-tla={actual[key]}"
    return {"verdict": verdict, **{key: actual[key] for key in COUNTERS}}


def save_failure(prefix, case_seed, family, directory, error):
    target = OUT_DIR / "fuzz-failures" / f"{prefix}-{family}-{case_seed:016x}"
    target.mkdir(parents=True, exist_ok=True)
    for file in directory.rglob("*"):
        if file.suffix in (".tla", ".cfg"):
            output = target / file.relative_to(directory)
            output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(file, output)
    (target / "failure.json").write_text(
        json.dumps({"seed": case_seed, "family": family, "error": str(error)}, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"FAIL {family} seed={case_seed:#018x}: {error}\nReplay files: {target}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=lambda value: int(value, 0), default=SEED)
    parser.add_argument("--moon-bin", type=lambda value: Path(value).resolve())
    parser.add_argument("--tlc-jar")
    parser.add_argument("--expressions", type=int, default=EXPRESSION_COUNT)
    parser.add_argument("--machines", type=int, default=MACHINE_COUNT)
    args = parser.parse_args()
    if min(args.expressions, args.machines) < 0:
        parser.error("case counts must be nonnegative")
    moon = args.moon_bin or find_moon_tla_bin()
    jar = ensure_tlc_jar(args.tlc_jar)
    rng = random.Random(args.seed)
    exprs = [
        (seed, family, expression(seed, family))
        for i in range(args.expressions)
        for seed in [rng.getrandbits(64)]
        for family in [FAMILIES[i % len(FAMILIES)]]
    ]
    rows, failures = [], Counter()
    with tempfile.TemporaryDirectory(prefix="moon-tla-fuzz-") as temp:
        root = Path(temp)
        # Batching by family allows successful cases to share one JVM startup.
        for family in FAMILIES:
            group = [case for case in exprs if case[1] == family]
            if not group:
                continue
            try:
                values = check_expressions(moon, jar, root / family, group)
            except (AssertionError, RuntimeError, AttributeError) as batch_error:
                failures_before = failures["expression"]
                for case in group:
                    seed, _, _ = case
                    directory = root / f"expr-{seed:x}"
                    try:
                        value, = check_expressions(moon, jar, directory, [case])
                    except (AssertionError, RuntimeError, AttributeError) as error:
                        save_failure("expression", seed, family, directory, error)
                        failures["expression"] += 1
                    else:
                        rows.append({"kind": "expression", "family": family, "seed": seed, "value": value})
                if failures["expression"] == failures_before:
                    save_failure("batch", args.seed, family, root / family, batch_error)
                    failures["batch"] += 1
            else:
                rows.extend({"kind": "expression", "family": family, "seed": seed, "value": value}
                            for (seed, _, _), value in zip(group, values, strict=True))
            print(f"Expressions {family}: {sum(row['family'] == family for row in rows)}/{len(group)}")
        for i in range(args.machines):
            seed = rng.getrandbits(64)
            family = MACHINE_FAMILIES[i % len(MACHINE_FAMILIES)]
            if i == 5:
                seed = 0x6D4CD1F8D4FCFC11  # regression found during this sprint
            spec, config, java_source = machine(seed, family)
            directory = root / f"machine-{seed:x}"
            try:
                result = check_machine(moon, jar, directory, spec, config, java_source, family)
            except (AssertionError, RuntimeError, KeyError) as error:
                save_failure("machine", seed, family, directory, error)
                failures["machine"] += 1
            else:
                rows.append({"kind": "machine", "family": family, "seed": seed, **result})
            if (i + 1) % 12 == 0:
                print(f"State machines: {i + 1 - failures['machine']}/{i + 1}")
    counts = Counter(row["kind"] for row in rows)
    summary = {
        "seed": args.seed, "passed": dict(counts), "failed": dict(failures),
        "families": dict(Counter(row["family"] for row in rows)), "cases": rows,
    }
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    (OUT_DIR / "fuzz-oracle-results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(f"Seed {args.seed:#x}: expressions {counts['expression']}/{args.expressions}, "
          f"machines {counts['machine']}/{args.machines}")
    raise SystemExit(int(bool(failures)))


if __name__ == "__main__":
    main()
