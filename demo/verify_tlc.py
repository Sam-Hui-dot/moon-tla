import argparse
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from itertools import combinations
from pathlib import Path

from oracle_manifest import T20, INDUSTRIAL, COMPLETIONS, case_ids, industrial_cases, require_cases, state_limit
from verification_evidence import digest, environment
from verify_graph import valuation, value_key, verify_graph
from verify_pcal import pluscal_report, verify_pluscal

ROOT = Path(__file__).resolve().parent.parent
SPECS_DIR = ROOT / "demo" / "specs"
CACHE_DIR = ROOT / "demo" / ".tlc-cache"
OUT_DIR = ROOT / "demo" / "out"

TLC_URL = "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar"
TLC_SHA1 = "bee4a54f3ee3d4afc347c3240ec2d9e93b075104"

SPEC_ORDER = [
    "DieHard",
    "TwoPhase",
    "TwoPhaseBuggy",
    "TwoPhaseSym",
    "MutexPeterson",
    "MutexBuggy",
    "PetersonLiveness",
    "StarvationBuggy",
    "RaftElection",
    "RaftElectionSym",
    "RaftSplitBrainBuggy",
    "PaxosConsensus",
    "PaxosSym",
    "BankTransfer",
    "BankTransferBuggy",
    "DiningPhilosophers",
    "TokenRing",
    "TokenRingLiveness",
    "EWD840",
    "StabilityBuggy",
    "Bakery",
    "ChandyLamport",
    "BagsDemo",
    "SlidingWindow",
    "TwoPhaseRefinement",
    "ComplexLtlNested",
    "ComplexLtlBuggy",
    "LeaderLease",
    "BakeryScale",
    "RaftLogScale",
    "BoundedView",
]

UPSTREAM_MODELS = [
    "MCChangRoberts",
    "DijkstraMutex",
    "TokenRing",
    "MissionariesAndCannibals",
    "Barrier",
    "GermanControl",
    "SpanTree",
    "ReadersWriters",
    "CoffeeCan",
    "HourClock",
    "SimpleAllocator",
    "CigaretteSmokers",
    "DieHard",
    "MCDieHarder",
    "DiningPhilosophers",
    "DiningPhilosophersPCal",
    "Chameneos",
    "MCMajority",
    "TCommit",
    "TwoPhase",
    "abstract",
    "AsynchInterface",
    "Channel",
    "ABCorrectness",
    "MCAlternatingBit",
    "MCInternalMemory",
    "MCLamportMutex",
    "ACP_NB_TLC",
    "ACP_SB_TLC",
    "MCInnerFIFO",
    "MC",
    "MCInnerSequential",
    "HourClock2",
]
T4_MODELS = (
    "Paxos", "Voting", "Consensus", "MCBakery", "MCBoulanger", "EWD840",
    "SyncTerminationDetection", "AsyncTerminationDetection", "EWD998", "EWD998PCal",
    "KeyValueStore", "Prisoner", "Prisoners", "FastPaxos", "PaxosCommit",
)
T5_MODELS = (
    "Simple", "SimpleRegular", "Lock", "Peterson", "MCTwoPhase",
    "MCFlashWithMutex", "MCFindHighest",
)
T6_MODELS = (
    "MCBinarySearch", "MCDistributedReplicatedLog", "MCtcp", "Queens", "MCEcho",
    "EWD687aPlusCal", "Slush",
)
T7_MODELS = ("APTokenRing", "bcastFolklore", "cf1s_folklore", "good", "MCCRDT", "MCInnerSerial")
T8_MODELS = (
    "nbacc_ray97", "nbacg_guer01", "SchedulingAllocator", "MCGermanCMPWithMutex",
    "MCGermanControl", "MCGermanData", "MCReachable", "MCParReach",
)
T8_GRAPH_CASES = {
    "upstream/nbacc_ray97.N1", "upstream/nbacg_guer01.N2",
    "upstream/SchedulingAllocator.C2R2", "upstream/MCGermanCMPWithMutex.N1",
    "upstream/MCGermanControl.N2", "upstream/MCGermanData.N2D2",
    "upstream/MCReachable.N2", "upstream/MCParReach.N2P2",
}
T12_MODELS = (
    "MCConsensus", "bosco", "c1cs", "LiveHourClock", "StaleShrink",
    "MCWriteThroughCache", "MCLiveWriteThroughCache", "MCLiveInternalMemory",
)
T12_GRAPH_CASES = {
    "upstream/MCConsensus",
    "upstream/bosco",
    "upstream/bosco.N1",
    "upstream/c1cs",
    "upstream/c1cs.N2V1",
    "upstream/LiveHourClock",
    "upstream/StaleShrink",
    "upstream/StaleShrink.N2R1L1D2",
    "upstream/StaleShrink.N2R1L2D2",
    "upstream/MCWriteThroughCache",
    "upstream/MCWriteThroughCache.P1A1V2Q1",
    "upstream/MCLiveWriteThroughCache",
    "upstream/MCLiveWriteThroughCache.P1A1V2Q1",
    "upstream/MCLiveInternalMemory",
    "upstream/MCLiveInternalMemory.P1A1V2",
    "upstream/MCLiveInternalMemory.P1A2V2",
}
T13_MODELS = (
    "aba_asyn_byz", "AllocatorImplementation", "AllocatorRefinement", "Barriers",
    "MCFlashWithMutexLive", "MCVoting", "MultiPaxos_MC", "SingleLaneBridge",
)
T13_GRAPH_CASES = {
    "upstream/AllocatorImplementation",
    "upstream/AllocatorImplementation.C1R1",
    "upstream/AllocatorImplementation.C1R2",
    "upstream/AllocatorRefinement.C1R1",
    "upstream/AllocatorRefinement.C1R2",
    "upstream/Barriers",
    "upstream/Barriers.N1",
    "upstream/Barriers.N3",
    "upstream/MCFlashWithMutexLive.N1D2",
    "upstream/MCFlashWithMutexLive.N1D3",
    "upstream/MCVoting",
    "upstream/MCVoting.A3V3B1",
    "upstream/MultiPaxos_MC",
    "upstream/MultiPaxos_MC.N1W2B2",
    "upstream/MultiPaxos_MC.N2W1B2",
    "upstream/SingleLaneBridge",
    "upstream/SingleLaneBridge.R1L1B1",
    "upstream/SingleLaneBridge.R1L2B2",
    "upstream/aba_asyn_byz",
    "upstream/aba_asyn_byz.N1",
}
T14_MODELS = (
    "Elevator", "FlashWithMutex", "FlashWithMutexCMP", "GermanCMPWithMutex",
    "GermanData", "LamportMutex", "MCDisruptor_MPMC", "MCDisruptor_SPMC",
)
T15_MODELS = ("VoucherCancel", "VoucherIssue", "VoucherLifeCycle", "VoucherRedeem", "VoucherTransfer")
T15_GRAPH_CASES = {
    *(f"upstream/MCInnerFIFO.{tag}" for tag in ("M2Q1", "M2Q2", "M2Q3", "M3Q1")),
    *(f"upstream/MCInnerSequential.{tag}Q1"
      for tag in ("P2R1A1V2", "P1R2A1V2", "P1R2A2V1", "P2R1A2V1")),
}
T16_GRAPH_CASES = {
    *(f"upstream/Paxos.{tag}" for tag in ("A1V3B2", "A2V3B1", "A1V4B1", "A3V3B1")),
    *(f"upstream/Voting.{tag}" for tag in ("A1V3B2", "A1V3B3", "A2V3B2", "A2V1B2",
                                          "A2V2B2", "A2V3B1", "A3V3B1")),
    *(f"upstream/FastPaxos.{tag}" for tag in ("R1V3B1", "R3V3B1", "R3V2B1", "R1V4B1")),
    *(f"upstream/SimpleAllocator.{tag}" for tag in ("C2R1Plain", "C2R2Plain", "C2R3Plain", "C3R1Plain")),
    *(f"upstream/MCAlternatingBit.{tag}" for tag in (
        "Data1Msg1Ack2", "Data1Msg2Ack1", "Data3Msg1Ack1", "Data3Msg1Ack2", "Data3Msg2Ack1", "Data3Msg2Ack2")),
    *(f"upstream/MCDisruptor_MPMC.{tag}" for tag in ("R1S1M3", "R1S2M2", "R2S2M2")),
    *(f"upstream/MCDisruptor_SPMC.{tag}" for tag in ("R1S1M3", "R1S2M2", "R2S2M2")),
    *(f"upstream/PaxosCommit.{tag}" for tag in ("RM1A2", "RM1A3")),
    *(f"upstream/LamportMutex.{tag}" for tag in ("N2C5", "N2C6")),
}
T17_GRAPH_CASES = {
    *(f"upstream/MCChangRoberts.{tag}" for tag in (
        "MCChangRoberts4", "MCChangRoberts5", "Termination4", "Termination5")),
    *(f"upstream/ReadersWriters.{tag}" for tag in ("Actors1", "Actors2")),
    *(f"upstream/DiningPhilosophers.{tag}" for tag in ("N8", "N9", "N10", "N11")),
    *(f"upstream/TokenRing.{tag}" for tag in ("N3M2", "N3M4", "N4M3", "N4M4", "N5M4", "N5M5")),
    *(f"upstream/SpanTree.{tag}" for tag in (
        "Triangle3", "Path4", "Star4", "Ring4", "Complete4", "Ring5", "Split5", "Diamond5", "Tree5", "Chord5")),
    *(f"upstream/SimpleAllocator.{tag}" for tag in (
        "LiveC1R2", "LiveC1R3", "LiveC2R1", "LiveC2R2", "LiveC2R3", "LiveC3R1", "LiveC4R1", "LiveC4R2")),
    *(f"upstream/EWD840.{tag}" for tag in ("NoMessagesN1", "NoMessagesN2", "NoMessagesN3", "NoMessagesN4")),
    *(f"upstream/GermanData.{tag}" for tag in ("N2D2", "N2D3")),
}
T18_MODELS = ("MCCheckpointCoordination", "MCKVsnap", "MC_HDiskSynod")
T18_GRAPH_CASES = {
    *(f"upstream/MCCheckpointCoordination.{tag}" for tag in ("N2L1", "N2L1Override", "N2L2", "N2L2Override")),
    *(f"upstream/MCKVsnap.{tag}" for tag in ("K1T2", "K1T3", "K2T1", "K2T2")),
    *(f"upstream/MC_HDiskSynod.{tag}" for tag in ("N1D1I1B1", "N1D1I1B2", "N1D1I1B3", "N1D1I2B1", "N1D1I2B2", "N2D2I1B1")),
}
T20_MODELS = ("APspanning", "EnvironmentController", "LockHS", "TLCSailfish1", "kvstore")
T20_GRAPH_CASES = {case for case, row in T20.items() if row[-1] is not None}
UPSTREAM_MODELS.extend((
    *T20_MODELS,
    *T4_MODELS, *T5_MODELS, *T6_MODELS, *T7_MODELS, *T8_MODELS,
    *T12_MODELS, *T13_MODELS, *T14_MODELS, *T15_MODELS, *T18_MODELS,
))

# These cfgs request symmetry, but every permuted domain is a singleton.
TRIVIAL_SYMMETRIES = {
    "upstream/MCFlashWithMutex.Safety1Nodes1Values",
    "upstream/MCGermanCMPWithMutex.N1",
}

# Keep these original configs for provenance and use the bounded cases in CI.
T7_ARCHIVED_CONFIGS = {
    ("bcastFolklore", "bcastFolklore"),
    ("cf1s_folklore", "cf1s_folklore"),
    ("MCInnerSerial", "MCInnerSerial"),
    ("MCCRDT", "MCCRDT"),
}
T7_GRAPH_CASES = {
    "upstream/APTokenRing.Small",
    "upstream/bcastFolklore.ThreeCorrect",
    "upstream/cf1s_folklore.ThreeCorrect",
    "upstream/good",
    "upstream/MCDistributedReplicatedLog",
    "upstream/MCDistributedReplicatedLog.AllExtending",
    "upstream/MCCRDT.TwoNodes",
    "upstream/MCInnerSerial.OneProcess",
}

UPSTREAM_DIR = SPECS_DIR / "upstream"
TLC_LIBRARY = UPSTREAM_DIR / "_libraries"
# ALIAS is a trace-only directive that TLC 1.7.4 predates.
TRACE_ALIAS = re.compile(r"(?m)^[ \t]*ALIAS\s+\w+[ \t]*(?:\\\*[^\n]*)?(?:\n|$)")

# The pinned Java release cannot evaluate \cdot. This temporary oracle
# models the two deterministic intermediate states with ordinary functions.
CRDT_REFERENCE = r"""---- MODULE MCCRDT ----
EXTENDS CRDT, FiniteSetsExt

Constraint == \A n \in Node : counter[n][n] <= 3
Minimize(c) ==
    LET m == Min({c[n][o] : n, o \in Node})
    IN [n \in Node |-> [o \in Node |-> c[n][o] - m]]
AfterIncrement(n) == [counter EXCEPT ![n][n] = @ + 1]
AfterGossip(n, o) ==
    LET MaxPair(a, b) == IF a > b THEN a ELSE b
    IN [counter EXCEPT ![o] = [k \in Node |-> MaxPair(counter[n][k], counter[o][k])]]
ReductionNext ==
    \E n, o \in Node :
        \/ Increment(n)
        \/ Gossip(n, o)
        \/ counter' = Minimize(AfterIncrement(n))
        \/ counter' = Minimize(AfterGossip(n, o))
====
"""


T11_GRAPH_CASES = {
    f"upstream/MCParReach.RefinesN{nodes}P{workers}"
    for nodes in (2, 3) for workers in (1, 2, 3)
}


def compare_graph(name, tla):
    if name in INDUSTRIAL:
        return INDUSTRIAL[name][-1] is not None
    return ((tla.parent.parent == UPSTREAM_DIR and tla.stem in T4_MODELS + T14_MODELS + T15_MODELS)
            or name in T7_GRAPH_CASES | T8_GRAPH_CASES | T11_GRAPH_CASES
            | T12_GRAPH_CASES | T13_GRAPH_CASES | T15_GRAPH_CASES | T16_GRAPH_CASES
            | T17_GRAPH_CASES | T18_GRAPH_CASES | T20_GRAPH_CASES)


def parse_shard(value):
    if not re.fullmatch(r"[1-9][0-9]*/[1-9][0-9]*", value):
        raise argparse.ArgumentTypeError("expected INDEX/TOTAL, e.g. 1/2")
    index, total = map(int, value.split("/"))
    if index > total:
        raise argparse.ArgumentTypeError("expected 1 <= INDEX <= TOTAL")
    return index, total


def oracle_cases(shard=None):
    cases = list(discover_cases())
    require_cases("tla", (name for name, *_ in cases))
    require_cases("graphs", (name for name, tla, *_ in cases if compare_graph(name, tla)))
    if shard is None:
        return cases
    selected = case_ids("tla", shard)
    return [case for case in cases if case[0] in selected]


def discover_cases():
    yield from industrial_cases()
    for name in SPEC_ORDER:
        tla = SPECS_DIR / f"{name}.tla"
        yield name, tla, tla.with_suffix(".cfg"), name == "BoundedView"
    for name in UPSTREAM_MODELS:
        tla = UPSTREAM_DIR / name / f"{name}.tla"
        primary_cfg = tla.with_suffix(".cfg")
        # Models with an archived original may have only named bounded runs.
        # Keep a missing primary an error unless it is explicitly archived.
        configs = sorted(tla.parent.glob("*.cfg"), key=lambda cfg: (cfg != primary_cfg, cfg.name))
        if not configs or not (primary_cfg.is_file() or (tla.parent / "original" / primary_cfg.name).is_file()):
            raise FileNotFoundError(f"Missing configuration for {name}")
        for cfg in configs:
            if (name, cfg.stem) in T7_ARCHIVED_CONFIGS:
                continue
            tag = f"upstream/{name}" if cfg == primary_cfg else f"upstream/{name}.{cfg.stem}"
            # TLC and moon-tla may choose different lassos on this VIEW quotient.
            yield tag, tla, cfg, tag != "upstream/MCDistributedReplicatedLog"



def is_official_jar(path: Path) -> bool:
    if not path.is_file():
        return False
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha1").hexdigest() == TLC_SHA1


def ensure_tlc_jar(custom_path: str | None) -> Path:
    if custom_path:
        p = Path(custom_path).resolve()
        if not is_official_jar(p):
            raise ValueError(f"TLC jar does not match the official v1.7.4 checksum: {p}")
        return p
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    jar = CACHE_DIR / "tla2tools.jar"
    if is_official_jar(jar):
        return jar
    print(f"Downloading official TLC v1.7.4 from {TLC_URL} ...")
    for attempt in range(1, 4):
        try:
            urllib.request.urlretrieve(TLC_URL, jar)
            if not is_official_jar(jar):
                raise ValueError("TLC v1.7.4 checksum mismatch")
            print(f"Downloaded {jar} ({jar.stat().st_size:,} bytes)")
            return jar
        except Exception as exc:
            print(f"Attempt {attempt} failed: {exc}", file=sys.stderr)
            if attempt == 3:
                raise
            time.sleep(2)


def itf_filename(name):
    return name.replace("/", "-") + ".itf.json"


def replay_industrial(binary, tla, cfg, itf, name):
    verdict, _, _, _, length, anchor, _ = INDUSTRIAL[name]
    data = json.loads(itf.read_text(encoding="utf-8"))
    if len(data["states"]) != length or data.get("loop") != (anchor - 1 if anchor else None):
        raise AssertionError(f"{name} wrong ITF length or loop")
    if anchor and (anchor != length or data["#meta"].get("moon-tla.loopAction") != "Stutter"):
        raise AssertionError(f"{name} expected terminal stuttering")
    command = [binary, "replay", tla, "--trace", itf, "--format", "json", "--cfg"]
    if anchor:
        # [Next]_vars permits stuttering. Check the prefix independently on
        # both explicit graphs below, and require the final node to be terminal.
        command.insert(-1, "--allow-stutter")

    def run(config, code):
        proc = subprocess.run([*command, config], capture_output=True, encoding="utf-8")
        if proc.returncode != code:
            raise AssertionError(f"{name} replay: {proc.stdout[-500:]} {proc.stderr}")
        return json.loads(proc.stdout)

    replay = run(cfg, int(verdict.startswith("INVARIANT:")))
    if verdict.startswith("INVARIANT:"):
        invariant = verdict.split(":")[1]
        failure = replay["failure"]
        if (failure["step"], failure["reason"]) != (length - 1, f"INVARIANT {invariant} is false"):
            raise AssertionError(f"{name} wrong failing observation: {failure}")
        # Replay every transition, retaining all the other invariants.
        source, count = re.subn(rf"(?m)^INVARIANT[ \t]+{re.escape(invariant)}[ \t]*$", "",
                                cfg.read_text(encoding="utf-8"))
        if count != 1:
            raise AssertionError(f"{name} expected one standalone invariant")
        with tempfile.TemporaryDirectory() as tmp:
            reduced = Path(tmp) / "Path.cfg"
            reduced.write_text(source, encoding="utf-8")
            replay = run(reduced, 0)
    if not replay["valid"] or replay["projected"] or len(replay["steps"]) != length + int(anchor is not None):
        raise AssertionError(f"{name} incomplete ITF replay")
    steps = [tuple(sorted((v["name"], value_key(v["value"])) for v in step["bindings"]))
             for step in replay["steps"]]
    if anchor and steps[-1] != steps[anchor - 1]:
        raise AssertionError(f"{name} open ITF loop")
    return steps[:length]


def complete_and_replay(binary, jar, tla, cfg, name, out, native, java):
    """Compare the full relation beyond safety stops, then check both paths on it."""
    itf = out / itf_filename(name)
    subprocess.run([binary, "check", tla, "--cfg", cfg, "--format", "itf", "--out", itf,
                    "--exit-zero"], check=True)
    path = replay_industrial(binary, tla, cfg, itf, name)
    blocks = re.findall(r"^State (\d+): <[^\n]+>\n(.*?)(?=\n\n)", java["raw"], re.M | re.S)
    if [int(i) for i, _ in blocks] != list(range(1, len(path) + 1)):
        raise AssertionError(f"{name} missing TLC states")
    java_path = [valuation(block) for _, block in blocks]
    moon_path = [tuple(sorted((b["name"], value_key(b["value"])) for b in step["bindings"]))
                 for step in native["trace"]]
    anchor = INDUSTRIAL[name][5]
    if anchor:
        if (moon_path.pop() != path[anchor - 1] or java["loop_start"] != anchor
                or f"State {anchor + 1}: Stuttering" not in java["raw"]):
            raise AssertionError(f"{name} different loop closure")
    if path != moon_path or path[-1] != java_path[-1]:
        raise AssertionError(f"{name} ITF path or TLC endpoint differs")
    with tempfile.TemporaryDirectory() as tmp:
        full, dot = Path(tmp) / "Full.cfg", Path(tmp) / "full.dot"
        source = re.sub(r"(?m)^INVARIANT[ \t]+\w+[ \t]*$", "", cfg.read_text(encoding="utf-8"))
        source = re.sub(r"(?m)^(?:PROPERTY|CHECK_DEADLOCK)[ \t]+\w+[ \t]*$", "", source)
        full.write_text(source + "\nCHECK_DEADLOCK FALSE\n", encoding="utf-8")
        counts = COMPLETIONS[name]
        checked, _ = run_moon_tla(binary, tla, full, graph_nodes=counts[0])
        reference, ms = run_java_tlc(jar, tla, full, graph_path=dot)
        for r, verdict in ((reference, reference["verdict"]), (checked, normalize_moon_verdict(checked))):
            if verdict != "OK" or (r["distinct_states"], r["states_generated"], r["diameter"]) != counts:
                raise AssertionError(f"{name} incomplete exhaustive search")
        graph = verify_graph(checked, dot, name)
        nodes = {n["id"]: valuation(n["detail"]) for n in checked["graph_nodes"]}
        starts = {nodes[n["id"]] for n in checked["graph_nodes"] if n["is_init"]}
        edges = {(nodes[e["from"]], nodes[e["to"]]) for e in checked["graph_edges"]}
        for trace in (path, java_path):
            if trace[0] not in starts or not set(zip(trace, trace[1:])) <= edges:
                raise AssertionError(f"{name} illegal path")
        if (anchor or java["verdict"] == "DEADLOCK") and any(a == path[-1] for a, _ in edges):
            raise AssertionError(f"{name} expected terminal state")
        if anchor:
            # A terminal stutter satisfies every weak fairness condition
            # here. Check shortest distance to the common anchor by BFS.
            seen, level = set(starts), starts
            for _ in range(anchor - 1):
                if path[-1] in seen:
                    raise AssertionError(f"{name} shorter path to loop")
                level = {b for a, b in edges if a in level} - seen
                seen.update(level)
            if path[-1] not in level:
                raise AssertionError(f"{name} unreachable loop")
        return graph, ms, digest(itf)


def witness_filename(name: str) -> str:
    module, _, config = name.removeprefix("upstream/").partition(".")
    return f"{module}-{config or module}-witness.json"


def built_binary(build_dir: Path) -> Path:
    for name in ("main.exe", "main"):
        candidate = build_dir / name
        if candidate.is_file():
            return candidate
    raise FileNotFoundError(f"moon-tla native binary not found in {build_dir}")


def find_moon_tla_bin(*, debug=False) -> Path:
    profile = "debug" if debug else "release"
    build_dir = ROOT / "_build" / "native" / profile / "build" / "cmd" / "main"
    print(f"Building native {profile} binary for moon-tla ...", flush=True)
    subprocess.run(
        ["moon", "build", "--target", "native", f"--{profile}", "--deny-warn", "cmd/main"],
        cwd=ROOT,
        check=True,
    )
    return built_binary(build_dir)


def run_moon_tla(
    bin_path: Path, tla: Path, cfg: Path, *, runner=subprocess.run, graph_nodes=80,
    pluscal=False, max_states=None, coverage=False,
) -> tuple[dict, float]:
    # Exercise moon-tla's Relation built-ins against the original Relation
    # source used by SANY and TLC. Keep all protocol sources and CFG verbatim.
    if tla.name == "MCEcho.tla" and (tla.parent / "Relation.tla").is_file():
        with tempfile.TemporaryDirectory(prefix="moon_echo_") as tmp:
            stage = Path(tmp)
            for module in tla.parent.glob("*.tla"):
                if module.name != "Relation.tla":
                    shutil.copyfile(module, stage / module.name)
            shutil.copyfile(cfg, stage / cfg.name)
            return run_moon_tla(
                bin_path, stage / tla.name, stage / cfg.name,
                runner=runner, graph_nodes=graph_nodes, pluscal=pluscal,
                max_states=max_states, coverage=coverage,
            )
    t0 = time.perf_counter()
    proc = runner(
        [
            str(bin_path),
            "check",
            str(tla),
            "--cfg",
            str(cfg),
            "--format",
            "json",
            "--exit-zero",
            "--max-graph-nodes",
            str(graph_nodes),
            *(["--pluscal"] if pluscal else []),
            *(["--coverage"] if coverage else []),
            *(["--max-states", str(max_states)] if max_states else []),
        ],
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    if proc.returncode:
        raise RuntimeError(f"moon-tla failed for {tla.name} ({proc.returncode}):\n{proc.stdout}{proc.stderr}")
    return json.loads(proc.stdout), elapsed_ms


def normalize_moon_verdict(res: dict) -> str:
    txt = res["status_text"]
    if txt.startswith("No errors"):
        return "OK"
    m = re.match(r"Invariant (\S+) is violated", txt)
    if m:
        return f"INVARIANT:{m.group(1)}"
    if txt.startswith("Deadlock"):
        return "DEADLOCK"
    m2 = re.match(r"Temporal property (\S+) is violated", txt)
    if m2:
        return f"LIVENESS:{m2.group(1)}"
    return txt


def run_java_tlc(
    jar: Path, tla: Path, cfg: Path, *, runner=subprocess.run, graph_path: Path | None = None,
    workers: str | int = 1,
) -> tuple[dict, float]:
    if not re.fullmatch(r"auto|[1-9][0-9]*", str(workers)):
        raise ValueError("workers must be a positive integer or auto")
    with tempfile.TemporaryDirectory(prefix="tlc_meta_") as meta_dir:
        java_tla, java_cfg = tla, cfg
        config = None
        if tla.name == "TokenRing.tla" and tla.parent == UPSTREAM_DIR / "TokenRing":
            original = cfg.read_text(encoding="utf-8")
            projected = TRACE_ALIAS.sub("", original)
            if projected != original:
                config = projected
        if config is not None or cfg.parent != tla.parent:
            # TLC resolves configuration names relative to the model directory.
            model_dir = Path(meta_dir) / "model"
            model_dir.mkdir()
            for module in tla.parent.glob("*.tla"):
                shutil.copyfile(module, model_dir / module.name)
            java_tla, java_cfg = model_dir / tla.name, model_dir / cfg.name
            if config is None:
                shutil.copyfile(cfg, java_cfg)
            else:
                java_cfg.write_text(config, encoding="utf-8")
        cmd = [
            "java",
            "-XX:+UseParallelGC",
            f"-DTLA-Library={TLC_LIBRARY}",
            f"-Djava.io.tmpdir={meta_dir}",
            "-Duser.language=en",
            "-Duser.country=US",
            "-cp",
            str(jar),
            "tlc2.TLC",
            "-workers",
            str(workers),
            "-cleanup",
            "-nowarning",
            "-metadir",
            str(Path(meta_dir) / "states"),
            *(["-dump", "dot", str(graph_path)] if graph_path else []),
            "-config",
            java_cfg.name,
            java_tla.name,
        ]
        t0 = time.perf_counter()
        proc = runner(
            cmd,
            cwd=java_tla.parent,
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        out = proc.stdout + "\n" + proc.stderr

    verdict = "UNKNOWN"
    if "Model checking completed. No error has been found." in out:
        verdict = "OK"
    else:
        m_inv = re.search(r"Error:\s+Invariant\s+(\S+)\s+is violated\.", out)
        if m_inv:
            verdict = f"INVARIANT:{m_inv.group(1)}"
        elif "Error: Deadlock reached." in out:
            verdict = "DEADLOCK"
        elif "Temporal properties were violated" in out:
            verdict = "LIVENESS"
        else:
            raise RuntimeError(f"Unexpected Java TLC output for {tla.name}:\n{out}")

    # Progress reports contain localised counts and can precede the final
    # result by many states. Read only the final totals.
    m_counts = re.search(
        r"^([\d,]+) states generated, ([\d,]+) distinct states found", out, re.MULTILINE
    )
    m_depth = re.search(r"The depth of the complete state graph search is (\d+)\.", out)
    if m_depth is None and verdict == "LIVENESS":
        m_depth = re.search(r"^Progress\((\d+)\).* 0 states left on queue\.", out, re.MULTILINE)
    state_headers = re.findall(r"^State\s+(\d+): <", out, flags=re.MULTILINE)
    back_to = re.search(r"^(?:State \d+: )?Back to state (\d+)", out, re.MULTILINE | re.IGNORECASE)
    stuttering = re.search(r"^State (\d+): Stuttering", out, re.MULTILINE)
    loop_start = int(back_to.group(1)) if back_to else len(state_headers) if stuttering else None

    return {
        "verdict": verdict,
        "distinct_states": int(m_counts.group(2).replace(",", "")) if m_counts else -1,
        "states_generated": int(m_counts.group(1).replace(",", "")) if m_counts else -1,
        "diameter": int(m_depth.group(1)) if m_depth else -1,
        "trace_len": len(state_headers),
        "has_loop": loop_start is not None,
        "loop_start": loop_start,
        "raw": out,
    }, elapsed_ms



def verify_in_sync_witness(moon, java):
    """Check both counterexamples on the original replicated-log VIEW."""
    def projection(c_logs):
        _, entries = value_key(c_logs)
        logs = tuple(tuple(v for _, v in sorted(seq[1])) for _, seq in sorted(entries))
        prefix = 0
        while all(len(log) > prefix and log[prefix] == logs[0][prefix] for log in logs):
            prefix += 1
        return tuple(log[prefix:] for log in logs)

    nodes = {n["id"]: projection(n["detail"].split(" = ", 1)[1]) for n in moon["graph_nodes"]}
    initial = {nodes[n["id"]] for n in moon["graph_nodes"] if n["is_init"]}
    edges = {(nodes[e["from"]], nodes[e["to"]]) for e in moon["graph_edges"]}
    moon_witness = [step["bindings"][0]["value"] for step in moon["trace"][:-1]]
    java_witness = re.findall(r"(?m)^cLogs = (.+)$", java["raw"])
    assert len(java_witness) == java["trace_len"], "missing Java cLogs counterexample state"
    for witness, anchor in (
        (moon_witness, moon["lasso_loop_start"]),
        (java_witness, java["loop_start"]),
    ):
        assert anchor is not None and 1 <= anchor <= len(witness), "invalid InSync loop anchor"
        path = [projection(c_logs) for c_logs in witness]
        assert path[0] in initial, "invalid InSync initial state"
        loop = path[anchor - 1:]
        for source, target in zip(path, [*path[1:], loop[0]]):
            assert source == target or (source, target) in edges, "invalid InSync quotient edge"
        assert any(
            all(state[i] != state[j] for state in loop)
            for i, j in combinations(range(len(loop[0])), 2)
        ), "InSync witness has no pair of permanently different logs"



# Valid counterexamples may use a different lasso or safety search prefix.
ALLOWED_DIFFERENCES = {
    "StarvationBuggy", "StabilityBuggy", "ComplexLtlBuggy",
    "upstream/MCDistributedReplicatedLog",
    "PlusCal/QueensPluscal/NoSolutions", "PlusCal/QueensPluscal/UnfairTermination",
}


def exact_oracle_matches(rows, pcal_rows):
    """Report cases with equal counters and witness length/anchor across all runs."""
    supplemental = [
        row["name"] for row in rows
        if (row["moon_witness_states"], row["moon_loop_start"])
        != (row["tlc_trace_len"], row["tlc_loop_start"])
    ]
    supplemental += [
        f"PlusCal/{row['name']}" for row in pcal_rows
        if any(stats != row["stats"][0] for stats in row["stats"])
        or any(witness != row["witnesses"][0] for witness in row["witnesses"])
    ]
    unexpected = set(supplemental) - ALLOWED_DIFFERENCES
    if unexpected:
        raise AssertionError(f"Unexpected oracle differences: {sorted(unexpected)}")
    return len(rows) + len(pcal_rows) - len(supplemental), supplemental


def verify_results(rows, pcal_rows, shard=None):
    require_cases("tla", (row["name"] for row in rows), shard)
    require_cases("graphs", (row["name"] for row in rows if row["graph"] is not None), shard)
    require_cases("pluscal", (row["name"] for row in pcal_rows), shard)
    return exact_oracle_matches(rows, pcal_rows)


def main() -> None:
    parser = argparse.ArgumentParser(description="Differential oracle against official Java TLC v1.7.4")
    parser.add_argument("--tlc-jar", default=None, help="Path to pre-downloaded tla2tools.jar")
    parser.add_argument("--jobs", type=int, default=1, help="concurrent independent models (default serial)")
    parser.add_argument("--pluscal-only", action="store_true", help="Run only the PlusCal translation oracle")
    parser.add_argument("--shard", type=parse_shard, metavar="INDEX/TOTAL",
                        help="Run a 1-based round-robin partition of each selected suite")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    shard = args.shard
    out = OUT_DIR
    if shard:
        index, total = shard
        print(f"Oracle shard {index}/{total}")
        out = OUT_DIR / f"shard-{index}-of-{total}"

    if shutil.which("java") is None:
        raise RuntimeError("Java runtime (`java`) not found in PATH")

    cases = [] if args.pluscal_only else oracle_cases(shard)
    jar = ensure_tlc_jar(args.tlc_jar)
    bin_path = find_moon_tla_bin()
    out.mkdir(parents=True, exist_ok=True)

    evidence = out / "oracle-evidence.json"
    if not shard:
        evidence.unlink(missing_ok=True)
    start = environment(bin_path, jar)
    pcal_rows = verify_pluscal(
        bin_path, jar, UPSTREAM_DIR, shard=shard, jobs=args.jobs,
        run_java=run_java_tlc, run_moon=run_moon_tla, normalize_moon=normalize_moon_verdict,
    )
    if args.pluscal_only:
        exact_oracle_matches([], pcal_rows)
    (out / "pcal-oracle-results.json").write_text(json.dumps(pcal_rows, indent=2), encoding="utf-8")
    (out / "pcal-oracle-summary.md").write_text(pluscal_report(pcal_rows), encoding="utf-8")
    algorithms = {row["name"].split("/")[0] for row in pcal_rows}
    print(f"PlusCal: {len(algorithms)} algorithms, {len(pcal_rows)}/{len(pcal_rows)} configurations")
    if args.pluscal_only:
        return

    def verify_case(case):
        name, tla, cfg, strict_witness = case
        max_states = state_limit(name)
        evidence = {}
        if name in COMPLETIONS:
            m_res, m_ms = run_moon_tla(bin_path, tla, cfg, graph_nodes=0)
            t_res, t_ms = run_java_tlc(jar, tla, cfg)
            graph, extra_ms, itf_hash = complete_and_replay(
                bin_path, jar, tla, cfg, name, out, m_res, t_res)
            evidence = {"completion": COMPLETIONS[name], "itf_sha256": itf_hash,
                        "completion_tlc_ms": extra_ms}
            print(f"GRAPH_ITF_OK {name} {graph}")
        elif compare_graph(name, tla):
            # Run ordinary search for timing, then export both complete graphs.
            m_res, m_ms = run_moon_tla(bin_path, tla, cfg, graph_nodes=0)
            with tempfile.TemporaryDirectory(prefix="tlc_graph_") as tmp:
                work = Path(tmp)
                dot = work / "states.dot"
                oracle_tla, oracle_cfg = tla, cfg
                if name == "upstream/MCCRDT.TwoNodes":
                    try:
                        run_java_tlc(jar, tla, cfg)
                    except RuntimeError as failure:
                        if "TLCGet(-Dtlc2.tool.impl.Tool.cdot) was undefined" not in str(failure):
                            raise
                    else:
                        raise AssertionError("expected the v1.7.4 action composition diagnostic")
                    oracle_tla = work / tla.name
                    oracle_tla.write_text(CRDT_REFERENCE, encoding="utf-8")
                    shutil.copyfile(tla.with_name("CRDT.tla"), work / "CRDT.tla")
                    oracle_cfg = work / cfg.name
                    shutil.copyfile(cfg, oracle_cfg)
                t_res, t_ms = run_java_tlc(jar, oracle_tla, oracle_cfg, graph_path=dot)
                checked, _ = run_moon_tla(
                    bin_path, tla, cfg, graph_nodes=m_res["distinct_states"],
                )
                graph = verify_graph(checked, dot, name)
                if name == "upstream/MCDistributedReplicatedLog":
                    verify_in_sync_witness(checked, t_res)
                    print(f"WITNESS_OK {name} both quotient lassos violate InSync")
                print(f"GRAPH_OK {name} {graph}")
        else:
            m_res, m_ms = run_moon_tla(bin_path, tla, cfg, max_states=max_states)
            t_res, t_ms = run_java_tlc(jar, tla, cfg)
            graph = None
        if name == "upstream/TokenRing":
            step = subprocess.run(
                [str(bin_path), "step", str(tla), "--cfg", str(cfg), "--format", "json"],
                cwd=ROOT, capture_output=True, text=True, encoding="utf-8", check=True,
            )
            bindings = json.loads(step.stdout)["trace"][0]["bindings"]
            if {binding["name"] for binding in bindings} != {"counter", "unique"}:
                raise AssertionError(f"TokenRing ALIAS rendering differs: {bindings}")
            print("ALIAS_OK upstream/TokenRing debugger field projection")

        requested = re.search(r"(?m)^\s*SYMMETRY\b", cfg.read_text(encoding="utf-8"))
        expect_symmetry = bool(requested and name not in TRIVIAL_SYMMETRIES
                               and not m_res["properties_checked"])
        if m_res["symmetry_applied"] != expect_symmetry:
            raise AssertionError(f"[{name}] unexpected symmetry mode")
        m_verdict = normalize_moon_verdict(m_res)
        t_verdict = t_res["verdict"]
        if name == "upstream/MCDistributedReplicatedLog":
            assert m_verdict == "LIVENESS:InSync", f"{name}: expected the original InSync counterexample"
        if name in {"upstream/MCChangRoberts.Termination", "upstream/MCChangRoberts.Termination4",
                    "upstream/MCChangRoberts.Termination5"} and m_verdict != "LIVENESS:Termination":
            raise AssertionError(f"[{name}] expected a Termination counterexample, got {m_verdict}")

        verdict_match = (m_verdict == t_verdict) or (
            m_verdict.startswith("LIVENESS") and t_verdict == "LIVENESS"
        )
        if not verdict_match:
            raise AssertionError(
                f"[{name}] verdict mismatch: moon-tla={m_verdict} vs TLC={t_verdict}"
            )

        m_distinct = m_res["distinct_states"]
        m_diam = m_res["diameter"]
        m_trace = len(m_res["trace"])
        m_witness = m_trace
        t_distinct = t_res["distinct_states"]
        t_diam = t_res["diameter"]
        t_trace = t_res["trace_len"]

        for moon_value, tlc_value, metric in (
            (m_distinct, t_distinct, "distinct states"),
            (m_res["states_generated"], t_res["states_generated"], "generated states"),
            (m_diam, t_diam, "search depth"),
        ):
            if moon_value != tlc_value:
                raise AssertionError(
                    f"[{name}] {metric} mismatch: moon-tla={moon_value} vs TLC={tlc_value}"
                )
        if m_verdict == "OK":
            sym_tag = ", SYM" if m_res.get("symmetry_applied") else ""
            parity_note = f"exact states={m_distinct}, diam={m_diam}{sym_tag}"
        elif m_verdict.startswith("LIVENESS"):
            loop_start = m_res.get("lasso_loop_start")
            if loop_start is None or not 1 <= loop_start < m_trace or not (t_trace and t_res["has_loop"]):
                raise AssertionError(f"[{name}] a checker did not report a liveness loop")
            # moon-tla repeats the loop anchor as the closing step, while TLC
            # prints a stuttering/back-to-state marker without state values.
            m_witness -= 1
            if strict_witness and (m_witness, loop_start) != (t_trace, t_res["loop_start"]):
                raise AssertionError(
                    f"[{name}] liveness witness mismatch: "
                    f"moon-tla={m_witness} states, anchor {loop_start} vs "
                    f"TLC={t_trace} states, anchor {t_res['loop_start']}"
                )
            parity_note = f"exact states={m_distinct}, diam={m_diam}, lasso={m_witness}/{t_trace}"
        else:
            if m_trace != t_trace:
                raise AssertionError(
                    f"[{name}] shortest trace length mismatch: moon-tla={m_trace} vs TLC={t_trace}"
                )
            parity_note = f"exact shortest trace={m_trace} states"

        if name in T20 or name in INDUSTRIAL:
            expected = (INDUSTRIAL if name in INDUSTRIAL else T20)[name]
            observed = (m_verdict, m_distinct, m_res["states_generated"], m_diam,
                        m_witness, m_res.get("lasso_loop_start"), graph and graph["edges"])
            if observed != expected:
                raise AssertionError(f"{name}: expected {expected}, got {observed}")
            if m_res.get("lasso_loop_start") is not None:
                trace = m_res["trace"]
                if trace[m_res["lasso_loop_start"] - 1]["state_id"] != trace[-1]["state_id"]:
                    raise AssertionError(f"{name}: unclosed lasso")
            if m_witness and name in T20:
                (out / witness_filename(name)).write_text(json.dumps({
                    "name": name, "native": m_res["trace"],
                    "tlc": t_res["raw"].split("State 1:", 1)[-1].split("Progress(", 1)[0],
                }, indent=2), encoding="utf-8")

        speedup = t_ms / m_ms if m_ms > 0 else 0.0
        row = {
            **evidence, "name": name,
            "verdict": m_verdict,
            "tlc_verdict": t_verdict,
            "moon_distinct": m_distinct,
            "tlc_distinct": t_distinct,
            "moon_generated": m_res["states_generated"],
            "tlc_generated": t_res["states_generated"],
            "moon_diam": m_diam,
            "tlc_diam": t_diam,
            "trace_len": m_trace,
            "moon_witness_states": m_witness,
            "tlc_trace_len": t_trace,
            "moon_loop_start": m_res.get("lasso_loop_start"),
            "tlc_loop_start": t_res["loop_start"],
            "moon_ms": m_ms,
            "tlc_ms": t_ms,
            "speedup": speedup,
            "parity_note": parity_note,
            "graph": graph,
        }
        print(
            f"ORACLE_OK {name:20s} verdict={m_verdict:26s} {parity_note:32s} "
            f"moon={m_ms:6.1f}ms vs TLC={t_ms:7.1f}ms ({speedup:5.1f}x)"
        )

        return row

    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        rows = list(pool.map(verify_case, cases))
    total_moon_ms = sum(r["moon_ms"] for r in rows)
    total_tlc_ms = sum(r["tlc_ms"] for r in rows)
    industrial_ms = sum(r["tlc_ms"] + r.get("completion_tlc_ms", 0)
                        for r in rows if r["name"] in INDUSTRIAL)
    print(f"Industrial Java time including exhaustive reruns: {industrial_ms:.1f} ms")

    # Only the shard containing the demo exports its showcase SVGs.
    if any(row["name"] == "RaftSplitBrainBuggy" for row in rows):
        for fmt, fname in [("trace-svg", "raft-splitbrain-trace.svg"), ("graph-svg", "raft-splitbrain-graph.svg")]:
            subprocess.run(
                [
                    str(bin_path), "check", str(SPECS_DIR / "RaftSplitBrainBuggy.tla"),
                    "--cfg", str(SPECS_DIR / "RaftSplitBrainBuggy.cfg"),
                    "--format", fmt, "--out", str(out / fname), "--exit-zero",
                ],
                cwd=ROOT,
                check=True,
            )

    exact, supplemental = verify_results(rows, pcal_rows, shard)
    upstream = [row["name"].split(".")[0] for row in rows if row["name"].startswith("upstream/")]
    upstream_configs = len(upstream)
    agg_speedup = total_tlc_ms / total_moon_ms if total_moon_ms > 0 else 0.0
    title = f"Shard {shard[0]}/{shard[1]}" if shard else "Full suite"
    notes = []
    if any(r["name"] == "upstream/MCCRDT.TwoNodes" for r in rows):
        notes.append("MCCRDT uses a finite Java reference because v1.7.4 cannot evaluate action composition.")
    if any(r["name"] == "upstream/MCDistributedReplicatedLog" for r in rows):
        notes.append("Both replicated-log witnesses replay on the common quotient graph and violate InSync.")
    md_lines = [
        f"## Official Java TLC v1.7.4 Differential Oracle — {title}",
        "",
        f"Passed {len(rows)} TLA+ and {len(pcal_rows)} PlusCal configurations.",
        "",
        f"Verified **{len(rows)}/{len(rows)}** model configurations against official `tlaplus/tlaplus v1.7.4` (single worker). All TLA+ verdicts and search counters matched. Safety failures stop exploration at the first violation.",
        f"{args.jobs} concurrent model slot(s). Timings are diagnostic only.",
        *notes,
        "",
        f"**{exact} exact matches** including PlusCal, with {len(supplemental)} additional counterexample "
        f"regressions: {', '.join(supplemental)}. The additional runs allow differences in a valid "
        "lasso or the exploration prefix through the first safety violation.",
        "",
        f"Complete graph comparison passed for {sum(row['graph'] is not None for row in rows)} configurations in this run.",
        "",
        "| Model | Verdict (Both) | Distinct (moon / TLC) | Generated (moon / TLC) | Diameter (moon / TLC) | Witness states (moon / TLC) | Native `moon-tla` | JVM `TLC v1.7.4` | Ratio |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for r in rows:
        diam_str = f"{r['moon_diam']} / {r['tlc_diam']}" if r["tlc_diam"] >= 0 else "—"
        trace_str = "—" if r["verdict"] == "OK" else f"{r['moon_witness_states']} / {r['tlc_trace_len']}"
        md_lines.append(
            f"| `{r['name']}` | `{r['verdict']}` | {r['moon_distinct']} / {r['tlc_distinct']} | "
            f"{r['moon_generated']} / {r['tlc_generated']} | {diam_str} | {trace_str} | "
            f"{r['moon_ms']:.1f} ms | {r['tlc_ms']:.1f} ms | **{r['speedup']:.1f}x** |"
        )
    md_lines.append(
        f"| **Total ({len(rows)} configurations)** | **{len(rows)}/{len(rows)} PASS** | — | — | — | — | **{total_moon_ms:.1f} ms** | **{total_tlc_ms:.1f} ms** | **{agg_speedup:.1f}x** |"
    )
    md_lines.append("")

    summary_path = out / "tlc-oracle-summary.md"
    summary_path.write_text("\n".join(md_lines), encoding="utf-8")
    (out / "tlc-oracle-results.json").write_text(
        json.dumps(rows, indent=2), encoding="utf-8"
    )
    if not shard:
        if environment(bin_path, jar) != start:
            raise RuntimeError("oracle inputs changed during verification")
        evidence.write_text(json.dumps({
            "environment": start,
            "files": {p.name: digest(p) for p in (out / "tlc-oracle-results.json",
                      out / "pcal-oracle-results.json")},
        }, indent=2), encoding="utf-8")
    total = len(rows) + len(pcal_rows)
    print(f"\nALL {total}/{total} CONFIGURATIONS PASSED THE JAVA TLC v1.7.4 ORACLE")
    print(f"Exact counters and witness metrics: {exact}; supplemental witness regressions: {len(supplemental)}")
    print(f"TLA+: {len(rows)}/{len(rows)} configurations")
    print(f"Upstream: {len(set(upstream))} models, {upstream_configs}/{upstream_configs} configurations")
    print(f"Aggregate: Native moon-tla {total_moon_ms:.1f} ms vs JVM TLC {total_tlc_ms:.1f} ms (TLC/native {agg_speedup:.1f}x)")
    print(f"Summary written to {summary_path}")


if __name__ == "__main__":
    main()
