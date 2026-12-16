"""Local judge smoke test. Requires MoonBit and Python, no JDK or browser."""
import json
from pathlib import Path
import subprocess
import tempfile
import time

from verify_tlc import SPECS_DIR, UPSTREAM_DIR, find_moon_tla_bin, run_moon_tla


def require(ok, message):
    if not ok:
        raise AssertionError(message)


def cli(binary, *args, code):
    proc = subprocess.run([binary, *args, "--format", "json"], capture_output=True,
                          text=True, encoding="utf-8")
    require(proc.returncode == code, f"{args}: {proc.stdout}{proc.stderr}")
    return json.loads(proc.stdout)


def witness(binary, work, name, invariant, kind, step, action, length, *, simulation):
    model = SPECS_DIR / (name + ".tla")
    config = model.with_name("TwoPhaseBuggyLarge.cfg") if name == "TwoPhaseBuggy" else model.with_suffix(".cfg")
    trace = work / "witness.itf.json"
    if simulation:
        result = cli(binary, "simulate", model, "--cfg", config, "--traces", "50",
                     "--depth", "64", "--seed", "42", "--itf-out", trace, code=1)
        require(result["traces_run"] == 1 and result["seed"] == 42, "unexpected sample")
    else:
        args = ("check", model, "--cfg", config, "--max-graph-nodes", "0")
        result = cli(binary, *args, code=1)
        subprocess.run([binary, *args, "--format", "itf", "--out", trace, "--exit-zero"], check=True)

    require(result["status"] == ["InvariantViolation", invariant], result["status_text"])
    d = result["diagnosis"]
    require(d["kind"] == kind and d["root_step"] == step, d)
    require(len(result["trace"]) == length and result["trace"][step-1]["action"] == action, d)
    require(any(e["step"] == step and e["from_step"] == step-1 and e["action"] == action
                for e in d["events"]), d)
    if kind == "raft_double_vote":
        vote = d["raft"]
        require(vote["term"] == ("2" if simulation else "1") and
                vote["first_candidate"] == vote["voter"] != vote["second_candidate"] and
                set(vote["leaders"]) == {vote["first_candidate"], vote["second_candidate"]} and
                action == f"GrantVote({vote['voter']}, {vote['second_candidate']})", vote)
    else:
        vote = d["two_phase"]
        require(set(vote["prepared"]) == {"r17", "r21"} and len(vote["missing"]) == 22 and
                (vote["committed"], vote["aborted"]) == ("r22", "r3") and
                vote["aborted"] in vote["missing"] and
                set(vote["prepared"] + vote["missing"]) == {f"r{i}" for i in range(1, 25)}, vote)

    # First prove all edges and TypeOK. Then reinstate the failed invariant.
    legal = work / "path.cfg"
    legal.write_text(config.read_text(encoding="utf-8").replace(invariant, ""), encoding="utf-8")
    replay = ("replay", model, "--trace", trace, "--cfg")
    path = cli(binary, *replay, legal, code=0)
    require(path["valid"] and not path["projected"] and len(path["steps"]) == length, path)
    require([s["bindings"] for s in path["steps"]] == [s["bindings"] for s in result["trace"]],
            "ITF state sequence differs from diagnostic trace")
    failure = cli(binary, *replay, config, code=1)["failure"]
    require(failure["step"] == length-1 and failure["reason"] == f"INVARIANT {invariant} is false",
            failure)
    mode = "simulation seed 42" if simulation else "BFS"
    print(f"PASS {config.stem} ({mode}) | root {step-1} -> {step} {action} | "
          f"ITF {length} states valid, {invariant} fails at index {length-1}")


def main():
    start = time.perf_counter()
    # Skip release optimization for the short demo. Benchmarks always use release.
    binary = find_moon_tla_bin(debug=True)
    print("PASS native build (debug)")
    with tempfile.TemporaryDirectory(prefix="moon-judge-") as tmp:
        raft = (binary, Path(tmp), "RaftSplitBrainBuggy", "ElectionSafety", "raft_double_vote")
        witness(*raft, 4, "GrantVote(n1, n2)", 7, simulation=False)
        witness(*raft, 10, "GrantVote(n3, n1)", 16, simulation=True)
        witness(binary, Path(tmp), "TwoPhaseBuggy", "TCConsistent", "two_phase_early_commit",
                17, "TMCommit", 18, simulation=True)

    allocator = UPSTREAM_DIR / "SimpleAllocator" / "SimpleAllocator.tla"
    for mode, expected in [("Plain", (False, 256, 1057, 8)), ("Sym", (True, 13, 64, 8))]:
        r, _ = run_moon_tla(binary, allocator, allocator.with_name(f"C6R1{mode}.cfg"), graph_nodes=0)
        stats = tuple(r[k] for k in ("symmetry_applied", "distinct_states", "states_generated", "diameter"))
        require(r["status_text"].startswith("No errors") and stats == expected, (mode, stats))
    print("PASS SimpleAllocator C6R1 | 256 -> 13 distinct, 1057 -> 64 generated, depth 8")
    print(f"PASS all local checks in {time.perf_counter()-start:.2f}s (including build)")


if __name__ == "__main__":
    main()
