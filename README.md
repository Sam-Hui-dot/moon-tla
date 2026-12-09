# moon-tla

Pure-MoonBit PlusCal compiler and TLA+ model checker with SVG counterexamples and a zero-upload browser studio.

- **Zero third-party dependencies** in the root library (`Sam-Hui-dot/moon-tla`), verified across all four MoonBit targets (`wasm`, `wasm-gc`, `js`, `native`) with `--deny-warn`.
- **Zero JVM dependency**: compiles directly to native binaries and browser JS/Wasm for millisecond-scale startup and interactive exploration.
- **Verified against official Java TLC `v1.7.4`** across **150 configurations**, including 134 TLA+ checks and 16 fresh-translation cases across eight upstream PlusCal algorithms.
- **Interactive Zero-Upload Browser Studio**: [https://sam-hui-dot.github.io/moon-tla/](https://sam-hui-dot.github.io/moon-tla/) — edit real TLA+ specs in the browser, toggle Symmetry Reduction and one-line protocol defects (Raft split-brain, Two-Phase Commit, Peterson Mutex, Fair Starvation Lasso), and inspect native SVG counterexample timelines and state-space graphs without uploading any files.

## Counterexample Visualization Preview

Running `moon-tla` on `demo/specs/RaftSplitBrainBuggy.tla` (3-node Raft election with the single-vote-per-term guard omitted) detects the shortest 6-step dual-leader counterexample (`ElectionSafety`) and renders native SVGs directly from MoonBit:

![Raft Split-Brain Counterexample Trace](docs/assets/raft-splitbrain-trace.svg)

## Official Java TLC `v1.7.4` Differential Oracle

Run `python -u demo/verify_tlc.py` to build the native release and replay both suites against Java TLC v1.7.4 with one worker. The table gives the primary configuration for each of the 33 upstream models in the 134-case TLA+ suite. [Upstream provenance and configuration notes](demo/specs/upstream/README.md)

| Upstream model | Matched configurations | Primary verdict | Distinct states | Generated states | Depth | Witness states |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| `MCChangRoberts` | 2/2 | `OK` | 137 | 227 | 10 | — |
| `DijkstraMutex` | 1/1 | `OK` | 660 | 1,322 | 29 | — |
| `TokenRing` | 1/1 | `OK` | 27 | 72 | 1 | — |
| `MissionariesAndCannibals` | 1/1 | `INVARIANT:Solution` | 61 | 225 | 12 | 12 |
| `Barrier` | 1/1 | `OK` | 64 | 194 | 7 | — |
| `GermanControl` | 1/1 | `OK` | 1,461 | 3,865 | 19 | — |
| `SpanTree` | 1/1 | `OK` | 1,236 | 10,278 | 5 | — |
| `ReadersWriters` | 1/1 | `OK` | 21,527 | 59,674 | 13 | — |
| `CoffeeCan` | 1/1 | `OK` | 5,150 | 20,002 | 1 | — |
| `HourClock` | 1/1 | `OK` | 12 | 24 | 1 | — |
| `SimpleAllocator` | 1/1 | `OK` | 400 | 1,633 | 6 | — |
| `CigaretteSmokers` | 4/4 | `OK` | 6 | 15 | 2 | — |
| `DieHard` | 2/2 | `INVARIANT:NotSolved` | 14 | 73 | 7 | 7 |
| `MCDieHarder` | 8/8 | `INVARIANT:NotSolved` | 14 | 73 | 7 | 7 |
| `DiningPhilosophers` | 6/6 | `OK` | 58 | 174 | 6 | — |
| `DiningPhilosophersPCal` | 6/6 | `OK` | 67 | 336 | 29 | — |
| `Chameneos` | 6/6 | `OK` | 34,534 | 104,697 | 13 | — |
| `MCMajority` | 6/6 | `OK` | 2,733 | 3,459 | 6 | — |
| `TCommit` | 5/5 | `OK` | 34 | 94 | 7 | — |
| `TwoPhase` | 5/5 | `OK` | 288 | 1,146 | 11 | — |
| `abstract` | 1/1 | `OK` | 4 | 5 | 3 | — |
| `AsynchInterface` | 5/5 | `OK` | 12 | 30 | 2 | — |
| `Channel` | 5/5 | `OK` | 12 | 30 | 2 | — |
| `ABCorrectness` | 5/5 | `OK` | 20 | 36 | 3 | — |
| `MCAlternatingBit` | 6/6 | `OK` | 80 | 352 | 7 | — |
| `MCInternalMemory` | 6/6 | `OK` | 4,408 | 21,400 | 10 | — |
| `MCLamportMutex` | 6/6 | `OK` | 191 | 384 | 22 | — |
| `ACP_NB_TLC` | 2/2 | `OK` | 4,284 | 23,988 | 19 | — |
| `ACP_SB_TLC` | 3/3 | `OK` | 54,944 | 218,352 | 21 | — |
| `MCInnerFIFO` | 1/1 | `OK` | 3,864 | 9,660 | 11 | — |
| `MC` (Single Lane Bridge) | 1/1 | `OK` | 3,605 | 20,181 | 29 | — |
| `MCInnerSequential` | 1/1 | `OK` | 3,528 | 24,368 | 9 | — |
| `HourClock2` | 1/1 | `OK` | 12 | 24 | 1 | — |
| **Total** | **103/103** | | | | | |

Safety-failure counters describe the search prefix through the first violation. Search depth numbers the initial layer as 1. The Chang–Roberts `Termination` case matches on verdict, four witness states and the loop anchor. The `BoundedView` fixture matches at 4 distinct states, 14 generated states and depth 4, with state and action constraints and a projected fingerprint.

The verifier writes the TLA+ results to `demo/out/tlc-oracle-summary.md` and `demo/out/tlc-oracle-results.json`. Those 134 configurations match on verdict and search counters. Some local liveness cases can produce valid lassos of different lengths.

The PlusCal oracle removes each vendored translation, reruns official `pcal.trans` and MoonBit on the algorithm comment, and checks both generated files with Java TLC. It checks the original vendored translation in Java and checks MoonBit's translation with the native engine. `--pluscal-only` runs the 16-case compiler suite. Results are in `demo/out/pcal-oracle-summary.md` and `demo/out/pcal-oracle-results.json`. [PlusCal case results](docs/conformance.md#3-pluscal-端到端对拍)

## Performance and Peak Memory

`python -u demo/benchmark.py --repeats 5 --baseline-bin PATH_TO_T2_BINARY` compares the two native releases with one Java TLC v1.7.4 worker. Every process must match the expected verdict, unique and generated state counts, and search depth. The native benchmark disables graph previews with `--max-graph-nodes 0` for both releases.

Medians below are from five separate processes per engine on Windows 11, Intel Core Ultra 9 275HX, MoonBit 0.1.20261126, and Temurin 17.0.10. The baseline is commit `b60b929`. Wall time includes process startup. Throughput uses generated states, and Windows peak RSS uses peak working set.

| Workload | Engine | Distinct | Generated | Diameter | Wall time | Generated/s | Peak RSS |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Grid 100x100 | moon-tla T2 | 10,000 | 20,001 | 199 | 49.1 ms | 407,542 | 12.7 MiB |
| Grid 100x100 | moon-tla T3 | 10,000 | 20,001 | 199 | 22.9 ms | 873,807 | 9.3 MiB |
| Grid 100x100 | Java TLC | 10,000 | 20,001 | 199 | 741.8 ms | 26,962 | 143.4 MiB |
| Grid 200x250 | moon-tla T2 | 50,000 | 100,001 | 449 | 148.3 ms | 674,253 | 29.9 MiB |
| Grid 200x250 | moon-tla T3 | 50,000 | 100,001 | 449 | 61.7 ms | 1,621,661 | 13.4 MiB |
| Grid 200x250 | Java TLC | 50,000 | 100,001 | 449 | 845.6 ms | 118,260 | 205.2 MiB |
| Grid 400x250 | moon-tla T2 | 100,000 | 200,001 | 649 | 280.2 ms | 713,816 | 51.5 MiB |
| Grid 400x250 | moon-tla T3 | 100,000 | 200,001 | 649 | 96.1 ms | 2,081,496 | 17.9 MiB |
| Grid 400x250 | Java TLC | 100,000 | 200,001 | 649 | 877.0 ms | 228,043 | 233.3 MiB |
| Grid 1000x500 | moon-tla T2 | 500,000 | 1,000,001 | 1499 | 1,436.2 ms | 696,306 | 224.2 MiB |
| Grid 1000x500 | moon-tla T3 | 500,000 | 1,000,001 | 1499 | 417.2 ms | 2,396,744 | 47.4 MiB |
| Grid 1000x500 | Java TLC | 500,000 | 1,000,001 | 1499 | 1,145.8 ms | 872,729 | 340.3 MiB |
| Grid 1000x1000 | moon-tla T2 | 1,000,000 | 2,000,001 | 1999 | 2,746.1 ms | 728,303 | 440.0 MiB |
| Grid 1000x1000 | moon-tla T3 | 1,000,000 | 2,000,001 | 1999 | 802.2 ms | 2,493,143 | 86.8 MiB |
| Grid 1000x1000 | Java TLC | 1,000,000 | 2,000,001 | 1999 | 1,410.1 ms | 1,418,313 | 493.6 MiB |
| RaftLogScale | moon-tla T2 | 29,923 | 143,953 | 22 | 1,042.6 ms | 138,073 | 30.1 MiB |
| RaftLogScale | moon-tla T3 | 29,923 | 143,953 | 22 | 554.9 ms | 259,443 | 13.4 MiB |
| RaftLogScale | Java TLC | 29,923 | 143,953 | 22 | 1,159.3 ms | 124,174 | 363.5 MiB |
| RaftLogScale (4 terms, 5 entries) | moon-tla T2 | 337,069 | 1,950,310 | 32 | 14,447.3 ms | 134,995 | 268.2 MiB |
| RaftLogScale (4 terms, 5 entries) | moon-tla T3 | 337,069 | 1,950,310 | 32 | 7,778.8 ms | 250,721 | 47.3 MiB |
| RaftLogScale (4 terms, 5 entries) | Java TLC | 337,069 | 1,950,310 | 32 | 3,769.6 ms | 517,382 | 1321.6 MiB |

## Supported TLA+ & TLC Features

See [docs/conformance.md](docs/conformance.md) for the complete TLC semantic conformance matrix and known gaps. Highlights include
- **Custom modules and higher-order operators**: `EXTENDS` loads sibling or supplied modules transitively and preserves `LOCAL` scope. Finite models can use named operator arguments, `LAMBDA`, `SortSeq`, and additional bag operators.
- **TLC state and action constraints and views**: `CONSTRAINT(S)` and `ACTION_CONSTRAINT(S)` restrict explored states and edges. `VIEW` projects the fingerprint while keeping full state bindings for traces.
- **`INSTANCE ModName [WITH ...]` & Refinement Mapping (`instance.mbt`, `v0.4.1`)**: Named (`TC == INSTANCE TCommit WITH rmState <- rmState`), unnamed, and parameterized module instantiation with same-file multi-module parsing, sibling `.tla` CLI auto-loading, capture-avoiding substitution with `Prime` distribution, and `[][Action]_vars` step-refinement verification (`TwoPhaseRefinement`).
- **General LTL via GPVW Generalized Büchi Automaton (`buchi.mbt`, `v0.4.1`)**: Arbitrary nested propositional LTL (`[]`, `<>`, `~>`, `/\`, `\/`, `=>`, `~`) compiled to NNF and on-the-fly GPVW GBA product graph with Emerson-Lei fair SCC pruning and shortest fair lasso reconstruction (`ComplexLtlNested`, `ComplexLtlBuggy`).
- **Compile-Time `VarSlot` Direct Addressing & Zero-Copy Lexical Chains (`eval.mbt`, `checker.mbt`, `v0.3.0–0.4.1`)**: Direct array slot resolution for state/primed variables, startup constant pre-evaluation, and persistent `LocalEnv`/`LocalOps` cons-lists.
- **Symmetry Reduction (`symmetry.mbt`)**: `SYMMETRY SymName` with `Permutations(S)` (exact lexicographically minimum canonical orbit representative for $|G| \le 120$, compressing `TwoPhaseSym` `288 -> 80`, `RaftElectionSym` `282 -> 56`, `PaxosSym` `3,921 -> 857`).
- **Per-Action `WF_v(A)` / `SF_v(A)` Emerson-Lei SCC Liveness (`liveness.mbt`)**: Top-level and quantified fairness (`\A p \in S : WF_v(Act(p))` / `SF_v(Act(p))`), `[]<>Q`, `<>[]P`, `[](P => <>[]Q)`, `<>[]P => []<>Q`, and Prefix/Cycle Lasso trace highlighting.
- **`RECURSIVE` Operator Declarations & `EXTENDS Bags`**: Standard `RECURSIVE Op(_, _)` and `Bags` multiset primitives.

- **Parser (`lexer.mbt`, `parser.mbt`, `cfg.mbt`)**:
  - Module headers/footers (`---- MODULE Name ----` / `====`), `EXTENDS`, `CONSTANTS`, `VARIABLES`, `ASSUME`, `LOCAL`, line comments `\*`, nested block comments `(* ... *)`.
  - Indentation-sensitive vertical conjunction (`/\\`) and disjunction (`\\/`) bullet lists.
  - Full expression & action syntax: operator definitions, `LET ... IN`, `IF ... THEN ... ELSE`, `CASE ... [] ... [] OTHER -> ...`, `\A` / `\E` / `CHOOSE` (including multi-variable and `<<x, y>>` tuple patterns), sets (`{...}`, `{x \in S : P}`, `{e : x \in S}`, `SUBSET`, `UNION`, `a..b`, `\cup`, `\cap`, `\`, `\X`), functions & records (`[x \in S |-> e]`, `[S -> T]`, `[a |-> 1]`, `[a : S]`, `DOMAIN`, chained `[f EXCEPT ![k].field = @ + 1]`), tuples/sequences (`<<...>>`, `\o`), primes `x'`, `UNCHANGED`, `ENABLED`, `[Next]_vars`, `WF_vars(Next)`, `SF_vars(Next)`.
  - Standard `.cfg` directives: `SPECIFICATION`, `INIT`, `NEXT`, `INVARIANT`/`INVARIANTS`, `PROPERTY`/`PROPERTIES`, `CONSTANT`/`CONSTANTS` (scalars, model values, sets, `<-` overrides), `CONSTRAINT(S)`, `ACTION_CONSTRAINT(S)`, `VIEW`, `SYMMETRY`, `CHECK_DEADLOCK`.
- **Evaluator & Standard Modules (`value.mbt`, `eval.mbt`)**:
  - Total-order canonical `TlaVal` with unique normal forms (functions with domain `1..n` unified with sequences/tuples; records unified with string-keyed functions) and 128-bit state fingerprinting.
  - Built-in semantics for `Naturals`, `Integers` (floor/Euclidean `\div` and `%`), `Sequences` (`Len`, `Head`, `Tail`, `Append`, `SubSeq`, `SelectSeq`, `Seq`), `FiniteSets` (`Cardinality`, `IsFiniteSet`), and `TLC` (`:>`, `@@`, `Print`, `PrintT`, `Assert`, `ToString`).
  - Symbolic membership checks for infinite/large domains (`Nat`, `Int`, `STRING`, `BOOLEAN`, `[S -> T]`, `[a : S]`, `SUBSET S`, `Seq(S)`).
- **Model Checker & Liveness (`checker.mbt`, `liveness.mbt`)**:
  - Nondeterministic `Init` / `Next` constraint solver with deferred conjunct resolution and automatic top-level action name attribution.
  - Exact BFS exploration guaranteeing shortest safety/deadlock counterexample traces and TLC-aligned diameter computation.
  - Tarjan strongly connected component (SCC) cycle detection for temporal properties (`[]P`, `<>P`, `P ~> Q`, `[](P => <>Q)`) with lasso counterexample reconstruction.
- **Visualization & Reporting (`viz.mbt`, `report.mbt`)**:
  - Native SVG counterexample sequence timelines (`render_trace_svg`) with per-step variable diffs and lasso loop-back arcs.
  - Layered BFS state-space graph SVGs (`render_state_graph_svg`) with hover state snapshots.
  - Plain-text (TLC-style), Markdown, and structured JSON reports.

## Library Usage (MoonBit)

Add `Sam-Hui-dot/moon-tla` in `moon.mod`:

```moonbit
import {
  "Sam-Hui-dot/moon-tla@0.4.1",
}
```

Check a specification programmatically and render SVG / Markdown diagnostics:

```moonbit
fn main raise {
  let tla =
    #|---- MODULE Counter ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|Init == x = 0
    #|Step == x < 5 /\ x' = x + 1
    #|Next == Step
    #|Bound == x < 3
    #|====
  let cfg = "INIT Init\nNEXT Next\nINVARIANT Bound"
  let result = @moon-tla.check_spec_sources(tla, cfg)
  println(@moon-tla.render_result_text(result))
  let svg = @moon-tla.render_trace_svg(result)
  println("SVG length: \{svg.length()}")
}
```

## Interactive Debugger

Select **Interactive Debugger** in the studio and choose an initial state. Each enabled choice shows its action name and variable changes. **Back** and **Trace step** move through the recorded path. Taking an action from an earlier state replaces the later path. Invariant results reflect the current cursor. **Export trace SVG** previews and downloads the path through that cursor. Enable **PlusCal** before starting a session on raw PlusCal.

The library constructor `simulation_from_sources(tla, cfg, pluscal=true)` translates PlusCal and prepares an inspectable session. Omit `pluscal` for TLA+. `init_states` and `next_steps` enumerate concrete choices, and `eval_in_state` and `check_invariants_in_state` accept state values in declaration order. `select_initial`, `advance` and `jump` use zero-based indexes. Call `back`, `trace`, or `trace_svg` to navigate or export the current path.

The CLI uses one-based choice indexes. The `enabled` array in JSON lists the indexes for the next `--choose`. `simulate` uses a reproducible seed and stops when it reaches the requested step count or a dead end.

```bash
moon-tla step demo/specs/RaftElection.tla --cfg demo/specs/RaftElection.cfg \
  --initial 1 --choose 1 --format json
moon-tla simulate demo/specs/RaftElection.tla --cfg demo/specs/RaftElection.cfg \
  --seed 42 --steps 10 --format svg --out trace.svg
```

## CLI Usage

Build the native CLI:

```bash
moon build --target native --release cmd/main
```

### PlusCal

`translate` emits a complete TLA+ module to stdout or `--out`. It inserts or replaces the `BEGIN TRANSLATION` / `END TRANSLATION` region. Pass the input path as `--out` to rewrite it in place. `check --pluscal` translates in memory and uses `Spec` by default unless the configuration selects another specification or supplies `INIT` / `NEXT`.

```bash
moon-tla translate demo/specs/upstream/QueensPluscal/QueensPluscal.tla --out QueensPluscal.tla
moon-tla check demo/specs/upstream/QueensPluscal/QueensPluscal.tla --pluscal \
  --cfg demo/specs/upstream/QueensPluscal/QueensPluscal.cfg
```

In MoonBit, call `translate_pluscal(source)` or `check_pluscal_spec(source, cfg)`. In the browser studio, choose a PlusCal preset or enable **PlusCal**, then select **Translate and Check**. **Generated TLA+** shows the complete translated module, and the timeline and state graph tabs display the check results.

The compiler supports C- and P-syntax, scalar and set processes, process-local state, weak and strong fairness, nondeterministic initialization, branch and loop statements, parallel updates, macros, and procedure stacks. Translation errors report the source line and column. [Supported constructs and boundaries](docs/conformance.md#2-当前边界)

Run model checking and export reports or SVGs:

```bash
# Terminal summary + shortest counterexample trace
./_build/native/release/build/cmd/main/main check demo/specs/RaftSplitBrainBuggy.tla \
  --cfg demo/specs/RaftSplitBrainBuggy.cfg

# Export native SVG counterexample timeline
./_build/native/release/build/cmd/main/main check demo/specs/RaftSplitBrainBuggy.tla \
  --cfg demo/specs/RaftSplitBrainBuggy.cfg \
  --format trace-svg --out trace.svg --exit-zero

# Export layered BFS state-space graph SVG
./_build/native/release/build/cmd/main/main check demo/specs/TwoPhaseBuggy.tla \
  --cfg demo/specs/TwoPhaseBuggy.cfg \
  --format graph-svg --out graph.svg --exit-zero

# Evaluate a standalone TLA+ expression
./_build/native/release/build/cmd/main/main eval "(-1) % 3"
```

## Development & Verification

```bash
# Format check + 4-target verification
moon fmt --check
for t in wasm wasm-gc js native; do
  moon check --target "$t" --deny-warn
  moon test --target "$t" --deny-warn
done

# Build and V8 smoke-test the zero-upload browser studio
python3 demo/build_web.py

# Compare the 134 TLA+ and 16 freshly translated PlusCal configurations
python3 demo/verify_tlc.py
```

For the headless browser check, serve `docs/` with `python -m http.server 18763 --bind 127.0.0.1 --directory docs`. With Playwright CLI installed, run the following from the repository root to exercise the checker, PlusCal translation, and debugger over HTTP.

```bash
playwright-cli -s=moon-tla open http://127.0.0.1:18763/index.html --browser msedge
playwright-cli -s=moon-tla run-code --filename demo/studio_browser.js
playwright-cli -s=moon-tla close
```

## Current Scope

- `--max-states` (default 200,000) limits complete `Init` candidates before deduplication and distinct states during BFS. `Init` streams branches and selected finite product domains. Predicates that reject candidates can still require scanning the domain, and expressions outside those streaming paths can still materialize finite sets.
- The checker uses single-worker in-memory BFS. Pure safety search retains the frontier and graph prefix, then replays predecessor choices to reconstruct the shortest counterexample. Temporal graph checks retain concrete states and edges. The benchmark uses one TLC worker.
- Proof scripts, temporal quantification, and TLC trace aliases remain outside the checker. TLA+ expressions in a generated module are subject to the checker's existing evaluation limits. [Conformance matrix](docs/conformance.md)

## License

Apache-2.0

## License & Third-Party Notices

- Project license: [Apache-2.0](LICENSE)
- Adapted TLA+ example specifications (`demo/specs/`): derived from [`tlaplus/Examples`](https://github.com/tlaplus/Examples) under the MIT License — see [demo/specs/LICENSE](demo/specs/LICENSE).
- Compiled browser bundle (`docs/moon-tla.js`) & `moonbitlang/core` Apache-2.0 §4(d) notices: see [NOTICE](NOTICE), [docs/NOTICE](docs/NOTICE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
