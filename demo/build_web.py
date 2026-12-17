import json
import shutil
import subprocess
from pathlib import Path

from verify_pcal import strip_pluscal_translation

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
SPECS_DIR = ROOT / "demo" / "specs"

PRESET_META = [
    {
        "id": "QueensPluscal",
        "title": "N-Queens (Fair PlusCal Search)",
        "tag": "PlusCal",
        "pluscal": True,
        "folder": "upstream/QueensPluscal",
        "description": "Translate the upstream P-syntax 4-queens solver and verify its invariants and termination.",
    },
    {
        "id": "QueensPluscalCounterexample",
        "title": "N-Queens (PlusCal Counterexample)",
        "tag": "PlusCal Violation",
        "pluscal": True,
        "folder": "upstream/QueensPluscal",
        "source": "QueensPluscal",
        "config": "NoSolutions",
        "description": "Translate the same algorithm, then find a placement that violates NoSolutions.",
    },
    {
        "id": "RaftSplitBrainBuggy",
        "title": "Raft Leader Election (Split-Brain Bug)",
        "tag": "Buggy",
        "pair": "RaftElection",
        "check_deadlock": True,
        "description": "GrantVote omits the guard currentTerm[cand] > currentTerm[voter] \\/ votedFor[voter] \\in {Nil, cand}, allowing two candidates to win majorities in the same term and violating ElectionSafety.",
    },
    {
        "id": "RaftElection",
        "title": "Raft Leader Election (Safe)",
        "tag": "Safe",
        "pair": "RaftSplitBrainBuggy",
        "check_deadlock": True,
        "description": "3-node Raft election protocol with term advancement, single-vote-per-term rule, and majority quorum check. Exhaustively verifies ElectionSafety across all reachable states.",
    },
    {
        "id": "TwoPhaseBuggy",
        "title": "Two-Phase Commit (Consistency Bug)",
        "tag": "Buggy",
        "pair": "TwoPhase",
        "check_deadlock": True,
        "description": "1-line defect injected in TMCommit: transaction manager commits as soon as any RM prepares instead of requiring all RMs, allowing one RM to commit while another aborts.",
    },
    {
        "id": "TwoPhaseBuggyLarge",
        "source": "TwoPhaseBuggy",
        "title": "Two-Phase Commit (24 RMs, Early Commit)",
        "tag": "Simulate",
        "simulation": {"traces": 50, "maxDepth": 64, "seed": 42},
        "description": "24 resource managers give at least 3^24 possible local-state combinations. "
                       "Seed 42 catches an early TMCommit on the first trace. "
                       "Inspect the highlighted guard, then replay the conflicting decisions.",
    },
    {
        "id": "TwoPhase",
        "title": "Two-Phase Commit (Safe)",
        "tag": "Safe",
        "pair": "TwoPhaseBuggy",
        "check_deadlock": True,
        "description": "Classic Gray/Lamport Two-Phase Commit over 3 Resource Managers (r1, r2, r3). Verifies TCConsistent (no RM commits while another aborts) across the complete state graph.",
    },
    {
        "id": "LockOrder",
        "title": "Two Locks (Global Order)",
        "tag": "Safe",
        "pair": "LockOrderBuggy",
        "coverage": True,
        "description": "Both workers take lock 1 before lock 2. Inject Bug to let each take its own lock first.",
    },
    {
        "id": "LockOrderBuggy",
        "title": "Two Locks (Circular Wait)",
        "tag": "Buggy",
        "config": "LockOrder",
        "pair": "LockOrder",
        "coverage": True,
        "description": "Compare the two TakeSecond guards at the deadlock. Follow the action to its source and replay the ITF path.",
    },
    {
        "id": "SharedGate",
        "title": "Three-Process Gate (Safe)",
        "tag": "Safe",
        "pair": "SharedGateBuggy",
        "coverage": True,
        "description": "Observe a free gate, then recheck all flags atomically in Acquire. Click Inject Bug to remove the recheck.",
    },
    {
        "id": "SharedGateBuggy",
        "config": "SharedGate",
        "title": "Three-Process Gate (Stale Check)",
        "tag": "Buggy",
        "pair": "SharedGate",
        "coverage": True,
        "description": "Acquire trusts an earlier observation. Jump to the conflicting entry, open Acquire in Action Coverage and replay the trace.",
    },
    {
        "id": "MutexBuggy",
        "coverage": True,
        "title": "Concurrent Mutual Exclusion (Race Bug)",
        "tag": "Buggy",
        "pair": "MutexPeterson",
        "check_deadlock": True,
        "description": "Two-process lock missing Peterson's tie-breaker turn variable: both processes observe the other's flag as FALSE and enter the critical section simultaneously.",
    },
    {
        "id": "MutexPeterson",
        "coverage": True,
        "title": "Peterson's Mutual Exclusion (Safe)",
        "tag": "Safe",
        "pair": "MutexBuggy",
        "check_deadlock": True,
        "description": "Peterson's 2-process mutual exclusion algorithm with flag array and turn tie-breaker. Verifies MutualExclusion across all interleavings.",
    },
    {
        "id": "BankTransferBuggy",
        "title": "Concurrent Bank Transfer (TOCTOU Race)",
        "tag": "Buggy",
        "pair": "BankTransfer",
        "check_deadlock": False,
        "description": "Two concurrent transfers read balance before deducting (check-then-act race), overdrafting the account and violating NoOverdraft.",
    },
    {
        "id": "BankTransfer",
        "title": "Atomic Bank Transfer (Safe)",
        "tag": "Safe",
        "pair": "BankTransferBuggy",
        "check_deadlock": False,
        "description": "Atomic debit-and-credit transfers preserving total balance conservation (TotalConserved) and non-negative balances (NoOverdraft).",
    },
    {
        "id": "DiningPhilosophers",
        "title": "Dining Philosophers (Circular Deadlock)",
        "tag": "Deadlock",
        "pair": None,
        "check_deadlock": True,
        "description": "3 philosophers each pick up their left fork before requesting their right fork, producing the canonical 3-step circular wait deadlock.",
    },
    {
        "id": "DieHard",
        "title": "Die Hard 3/5-Gallon Jugs (Shortest Solution)",
        "tag": "Puzzle",
        "pair": None,
        "check_deadlock": True,
        "description": "Lamport's classic TLA+ puzzle: violating NotSolved (big # 4) synthesizes the shortest 6-step water pouring sequence via BFS.",
    },
    {
        "id": "TokenRing",
        "title": "Distributed Token Ring (Safe)",
        "tag": "Safe",
        "pair": None,
        "check_deadlock": True,
        "description": "4-node distributed token ring verifying single-token exclusivity (SingleToken) and ring circulation across all reachable states.",
    },
    {
        "id": "PaxosConsensus",
        "title": "Synod Paxos Consensus (Safe, 3,921 states)",
        "tag": "Safe",
        "pair": None,
        "check_deadlock": False,
        "description": "Lamport Single-Decree Synod Paxos over 3 Acceptors, 2 Values, and 2 Ballots. Verifies Agreement (at most one chosen value) across 3,921 distinct states.",
    },
    {
        "id": "TwoPhaseSym",
        "title": "Two-Phase Commit (SYMMETRY Permutations)",
        "tag": "Symmetry",
        "pair": "TwoPhase",
        "check_deadlock": True,
        "description": "3-RM Two-Phase Commit with SYMMETRY Permutations(RM), compressing 288 states down to 80 canonical quotient states (3.6x reduction, exact TLC match).",
    },
    {
        "id": "PetersonLiveness",
        "title": "Peterson's Lock (Per-Action WF Liveness)",
        "tag": "Liveness",
        "pair": "StarvationBuggy",
        "check_deadlock": True,
        "description": "Peterson's mutual exclusion with quantified per-process weak fairness (\\A i \\in Procs : WF_vars(ProcStep(i))). Proves StarvationFree ((pc[i] = \"wait\") ~> (pc[i] = \"cs\")).",
    },
    {
        "id": "StarvationBuggy",
        "title": "Biased Lock (Fair Starvation Lasso Bug)",
        "tag": "Liveness Bug",
        "pair": "PetersonLiveness",
        "check_deadlock": True,
        "description": "Biased 2-process lock missing Peterson's turn tie-breaker. Even under per-process weak fairness, Emerson-Lei SCC pruning catches the exact fair starvation Lasso cycle.",
    },
    {
        "id": "TokenRingLiveness",
        "title": "Token Ring (Infinitely-Often []<> Liveness)",
        "tag": "Liveness",
        "pair": "TokenRing",
        "check_deadlock": True,
        "description": "4-node fair token ring verifying \\A n \\in Nodes : []<>(holder = n) under WF_holder(Next).",
    },
    {
        "id": "TwoPhaseRefinement",
        "title": "Two-Phase Commit Refines TCommit (INSTANCE WITH)",
        "tag": "Refinement",
        "pair": "TwoPhase",
        "check_deadlock": True,
        "extra_modules": ["TCommit"],
        "description": "Lamport refinement mapping via TC == INSTANCE TCommit WITH rmState <- rmState, verifying both INVARIANT TC!TCConsistent and temporal step property TC!TCSpec across 288 states.",
    },
    {
        "id": "ComplexLtlNested",
        "title": "Nested LTL via GPVW Generalized Buchi (Safe)",
        "tag": "GBA LTL",
        "pair": "ComplexLtlBuggy",
        "check_deadlock": True,
        "description": "Verifies general nested temporal formulas <>(phase = \"live\" /\\ [](count >= 2)) and ([]<>(count = 3)) => (<>[](phase = \"live\")) using on-the-fly GPVW Generalized Buchi Automaton.",
    },
    {
        "id": "ComplexLtlBuggy",
        "title": "Nested LTL Oscillation (GBA Fair Lasso Bug)",
        "tag": "GBA Bug",
        "pair": "ComplexLtlNested",
        "check_deadlock": True,
        "description": "Violates <>(mode = \"b\" /\\ [](x = 1)) under weak fairness; GPVW GBA product graph + Emerson-Lei SCC pruning synthesizes the exact 4-state fair lasso counterexample.",
    },
    {
        "id": "LeaderLease",
        "title": "Distributed Leader Lease Renewal (Safe)",
        "tag": "Safe",
        "pair": None,
        "check_deadlock": True,
        "description": "3-node leader lease protocol with bounded term progression, lease renewal, and expiry verifying LeaseSafety across 22 reachable states.",
    },
]


def main() -> None:
    cmd = ["moon", "build", "--target", "js", "--release", "--deny-warn", "web"]
    print("Running:", " ".join(cmd))
    subprocess.run(cmd, cwd=ROOT, check=True)

    built_js = ROOT / "_build" / "js" / "release" / "build" / "web" / "web.js"
    if not built_js.exists():
        raise FileNotFoundError(f"Expected JS build artifact not found: {built_js}")

    DOCS.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ROOT / "LICENSE", DOCS / "LICENSE")
    shutil.copy2(ROOT / "NOTICE", DOCS / "NOTICE")
    target_js = DOCS / "moon-tla.js"
    header = (
        "// Sam-Hui-dot/moon-tla browser bundle — Apache-2.0.\n"
        "// Links portions of moonbitlang/core (Apache-2.0) and embedded third-party components.\n"
        "// Full license text: ./LICENSE | Third-party notices: ./NOTICE\n"
    )
    target_js.write_text(header + built_js.read_text(encoding="utf-8"), encoding="utf-8")
    print(f"Wrote {target_js} ({target_js.stat().st_size} bytes) + docs/LICENSE + docs/NOTICE")

    samples = []
    for meta in PRESET_META:
        folder = SPECS_DIR / meta.get("folder", "")
        tla_path = folder / f"{meta.get('source', meta['id'])}.tla"
        cfg_path = folder / f"{meta.get('config', meta['id'])}.cfg"
        entry = dict(meta)
        tla_text = tla_path.read_text(encoding="utf-8")
        if meta.get("pluscal"):
            tla_text = strip_pluscal_translation(tla_text)
        for extra_mod in meta.get("extra_modules", []):
            tla_text += "\n\n" + (SPECS_DIR / f"{extra_mod}.tla").read_text(encoding="utf-8")
        entry["tla"] = tla_text
        entry["cfg"] = cfg_path.read_text(encoding="utf-8")
        samples.append(entry)

    samples_js = DOCS / "samples.js"
    samples_js.write_text(
        "globalThis.MOON_TLA_SAMPLES = " + json.dumps(samples, ensure_ascii=False) + ";\n",
        encoding="utf-8",
    )
    print(f"Wrote {samples_js} ({samples_js.stat().st_size} bytes, {len(samples)} presets)")

    smoke = (
        "require('./docs/moon-tla.js');\n"
        "require('./docs/samples.js');\n"
        "const M = globalThis.MoonTla;\n"
        "const simple = '---- MODULE Steps ----\\nEXTENDS Naturals\\nVARIABLE x\\nInit == x = 0\\nStep == x < 2 /\\\\ x\\' = x + 1\\nNext == Step\\nSafe == x < 2\\n====';\n"
        "const debug = M.startDebugger(simple, 'INVARIANT Safe');\n"
        "const fail = (msg) => { throw new Error(msg); };\n"
        "if (debug('initials').initials.length !== 1) fail('missing debugger initial state');\n"
        "if (debug('initial', 0).choices[0].action !== 'Step') fail('missing action name');\n"
        "if (!debug('next', 0).invariants[0].holds || debug('next', 0).invariants[0].holds) fail('wrong invariant');\n"
        "if (debug('back').position !== 1 || debug('jump', 2).position !== 2) fail('wrong cursor');\n"
        "if (!debug('svg').svg.includes('moon-tla-trace')) fail('missing simulation SVG');\n"
        "console.log('WEB_DEBUGGER_OK');\n"
        "const fair = '---- MODULE FairDefault ----\\n(* --fair algorithm FairDefault { { Start: skip; } } *)\\n====';\n"
        "const defaultSpec = M.checkPlusCal(fair, 'PROPERTY Termination');\n"
        "if (!defaultSpec.ok || !defaultSpec.result.status_text.startsWith('No errors')) throw new Error('PlusCal should use Spec by default');\n"
        "const badCfg = M.checkPlusCal(fair, 'SPECIFICATION');\n"
        "if (badCfg.ok || !badCfg.error || badCfg.translated_tla !== defaultSpec.translated_tla) fail('missing config error or translation');\n"
        "const badCheck = M.checkPlusCal(fair, 'INVARIANT UndefinedOp');\n"
        "if (badCheck.ok || !badCheck.error?.includes('UndefinedOp') || badCheck.translated_tla !== defaultSpec.translated_tla) fail('missing check error or translation');\n"
        "const badSource = M.checkPlusCal('---- MODULE NoAlgorithm ----\\n====', '');\n"
        "if (badSource.ok || !badSource.error || 'translated_tla' in badSource) fail('unexpected translation on invalid input');\n"
        "const patterns = {MutexBuggy:'mutex_stale_check', SharedGateBuggy:'mutex_stale_check', RaftSplitBrainBuggy:'raft_double_vote', TwoPhaseBuggy:'two_phase_early_commit', StarvationBuggy:'starvation_lasso'};\n"
        "const assert = require('node:assert/strict');\n"
        "assert.equal(MOON_TLA_SAMPLES.filter(s => !s.simulation).length, 26);\n"
        "assert.ok(MOON_TLA_SAMPLES.find(s => s.id === 'TwoPhaseBuggyLarge')?.simulation);\n"
        "const sim = M.simulateSpec;\n"
        "const opts = {traces:3, maxDepth:1, seed:0, coverage:true};\n"
        "const sampled = sim(simple, '', opts);\n"
        "assert.equal(sampled.diagnosis, null);\n"
        "assert.match(sampled.trace_svg, /SAMPLED/);\n"
        "assert.match(sampled.markdown, /Sampled Trace/);\n"
        "assert.doesNotMatch(sampled.markdown, /Counterexample|Graph Diameter/);\n"
        "const sr = sampled.result;\n"
        "assert.deepEqual([sr.seed,sr.traces_run,sr.sampled_states,sr.distinct_states,sr.longest_depth], [0,3,6,2,1]);\n"
        "assert.equal(sr.coverage.complete, false);\n"
        "assert.equal(sim(simple,'',{max_depth:0}).result.trace.length, 1);\n"
        "assert.equal(sim(simple,'',{traces:0}).ok, false);\n"
        "assert.equal(sim(simple,'',{seed:2147483648}).ok, false);\n"
        "assert.equal(sim(simple,'',{maxDepth:-1}).ok, false);\n"
        "assert.equal(sim(simple,'',{maxDepth:1.5}).ok, false);\n"
        "assert.match(sim(simple,'CHECK_DEADLOCK FALSE',{checkDeadlock:true}).result.status_text, /Deadlock/);\n"
        "assert.match(sim(simple,'',{check_deadlock:false}).result.status_text, /No errors/);\n"
        "assert.match(sim(simple,'CHECK_DEADLOCK FALSE').result.status_text, /No errors/);\n"
        "const pc = sim(fair,'',{...opts,pluscal:true});\n"
        "assert.equal(pc.translated_tla, defaultSpec.translated_tla);\n"
        "assert.ok(pc.result.coverage.actions.some(row => row.source?.label === 'Start'));\n"
        "assert.equal(sim(fair,'SPECIFICATION',{pluscal:true}).translated_tla, pc.translated_tla);\n"
        "console.log('WEB_SIMULATE_API_OK');\n"
        "for (const s of globalThis.MOON_TLA_SAMPLES) {\n"
        "  if (s.simulation) {\n"
        "    const run = () => sim(s.tla, s.cfg, {...s.simulation, coverage:true});\n"
        "    const t = performance.now(), response = run(), ms = performance.now() - t;\n"
        "    assert.deepEqual(response, run());\n"
        "    const {result:r, diagnosis:d, trace_itf:itf, trace_svg:svg} = response;\n"
        "    assert.deepEqual(r.status, ['InvariantViolation','TCConsistent']);\n"
        "    assert.deepEqual([r.seed,r.traces_run,r.sampled_states,r.longest_depth,r.trace.length], [42,1,18,17,18]);\n"
        "    assert.equal(d.kind, 'two_phase_early_commit');\n"
        "    assert.equal(d.root_step, 17);\n"
        "    assert.equal(r.trace[d.root_step-1].action, 'TMCommit');\n"
        "    assert.match(svg, /\\[ROOT CAUSE\\]/);\n"
        "    assert.equal(r.coverage.actions.reduce((n,a) => n+a.hits,0), r.sampled_states);\n"
        "    assert.equal(JSON.parse(itf).states.length, r.trace.length);\n"
        "    assert.ok(M.replayTrace(s.tla, s.cfg.replace(' TCConsistent',''), itf).result.valid);\n"
        "    const failure = M.replayTrace(s.tla, s.cfg, itf).result.failure;\n"
        "    assert.equal(failure.step, 17);\n"
        "    assert.match(failure.reason, /TCConsistent/);\n"
        "    console.log('WEB_SIMULATE_OK', s.id, ms.toFixed(1)+' ms', 'distinct='+r.distinct_states, d.summary);\n"
        "    continue;\n"
        "  }\n"
        "  const check = s.pluscal ? M.checkPlusCal : M.checkSpec;\n"
        "  const res = check(s.tla, s.cfg, { maxStates: 100000, maxGraphNodes: 80 });\n"
        "  if (!res.ok) throw new Error('web checkSpec failed for ' + s.id + ': ' + res.error);\n"
        "  if (s.pluscal && !res.translated_tla.includes('BEGIN TRANSLATION')) throw new Error('missing translated source');\n"
        "  if (s.id === 'QueensPluscal' && !res.result.status_text.startsWith('No errors')) throw new Error('Queens proof failed');\n"
        "  if (s.id === 'QueensPluscalCounterexample' && (!res.result.status_text.includes('Invariant NoSolutions is violated') || !res.result.trace.length)) throw new Error('missing PlusCal counterexample');\n"
        "  const d = res.diagnosis, trace = res.result.trace;\n"
        "  if (patterns[s.id]) {\n"
        "    const safe = MOON_TLA_SAMPLES.find(other => other.id === s.pair);\n"
        "    if (d?.kind !== patterns[s.id] || !d.guard_condition || !safe.tla.includes(d.guard_condition)) fail('bad diagnosis or guard for ' + s.id);\n"
        "    if (!d.events.some(e => e.step === d.root_step) || !res.trace_svg.includes('[ROOT CAUSE]')) fail('missing root for ' + s.id);\n"
        "    console.log('WEB_DIAGNOSIS_OK', s.id, trace[d.root_step-1].action, d.summary);\n"
        "  } else if (s.id === 'LockOrderBuggy' || s.id === 'DiningPhilosophers') {\n"
        "    assert.equal(d.kind, 'deadlock_guard');\n"
        "    assert.equal(d.deadlock.blocked_actions.length, s.id === 'LockOrderBuggy' ? 6 : 9);\n"
        "    assert.ok(M.replayTrace(s.tla,s.cfg,res.trace_itf).result.valid);\n"
        "  } else if (trace.length) {\n"
        "    if (d?.kind !== 'generic' || d.events.length || d.root_step || d.guard_condition || !res.trace_itf) fail('bad fallback for ' + s.id);\n"
        "  } else if (d !== null) fail('unexpected diagnosis for ' + s.id);\n"
        "  if (!res.trace_svg.includes('moon-tla-trace')) throw new Error('missing trace svg for ' + s.id);\n"
        "  if (!res.graph_svg.includes('moon-tla-graph')) throw new Error('missing graph svg for ' + s.id);\n"
        "  console.log('WEB_SMOKE_OK', s.id, 'status=' + res.result.status_text, 'distinct=' + res.result.distinct_states, 'diam=' + res.result.diameter, 'trace=' + res.result.trace.length);\n"
        "}\n"
    )
    subprocess.run(["node", "-e", smoke], cwd=ROOT, check=True)
    subprocess.run(["node", "demo/test_studio.cjs"], cwd=ROOT, check=True)


if __name__ == "__main__":
    main()
