# moon-tla

Pure-MoonBit PlusCal compiler and TLA+ model checker with SVG counterexamples and a zero-upload browser studio.

- **Zero third-party dependencies** in the root library (`Sam-Hui-dot/moon-tla`), verified across all four MoonBit targets (`wasm`, `wasm-gc`, `js`, `native`) with `--deny-warn`.
- **Zero JVM dependency**: compiles directly to native binaries and browser JS/Wasm for millisecond-scale startup and interactive exploration.
- **Verified against official Java TLC `v1.7.4`** across **146 configurations**. The existing 130 TLA+ cases are joined by 16 fresh-translation cases across eight upstream PlusCal algorithms.
- **Interactive Zero-Upload Browser Studio**: [https://sam-hui-dot.github.io/moon-tla/](https://sam-hui-dot.github.io/moon-tla/) — edit real TLA+ specs in the browser, toggle Symmetry Reduction and one-line protocol defects (Raft split-brain, Two-Phase Commit, Peterson Mutex, Fair Starvation Lasso), and inspect native SVG counterexample timelines and state-space graphs without uploading any files.

## Counterexample Visualization Preview

Running `moon-tla` on `demo/specs/RaftSplitBrainBuggy.tla` (3-node Raft election with the single-vote-per-term guard omitted) detects the shortest 6-step dual-leader counterexample (`ElectionSafety`) and renders native SVGs directly from MoonBit:

![Raft Split-Brain Counterexample Trace](docs/assets/raft-splitbrain-trace.svg)

## Official Java TLC `v1.7.4` Differential Oracle

Run `python -u demo/verify_tlc.py` to build the native release and replay both suites against Java TLC v1.7.4 with one worker. The table gives the primary configuration for each of the 29 upstream models in the 130-case TLA+ suite. [Upstream provenance and configuration notes](demo/specs/upstream/README.md)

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
| **Total** | **99/99** | | | | | |

Safety-failure counters describe the search prefix through the first violation. Search depth numbers the initial layer as 1. The Chang–Roberts `Termination` case matches on verdict, four witness states and the loop anchor. The `BoundedView` fixture matches at 4 distinct states, 14 generated states and depth 4, with state and action constraints and a projected fingerprint.

The verifier writes the TLA+ results to `demo/out/tlc-oracle-summary.md` and `demo/out/tlc-oracle-results.json`. Those 130 configurations match on verdict and search counters. Two legacy local liveness cases, `StabilityBuggy` and `ComplexLtlBuggy`, produce valid lassos of different lengths.

The PlusCal oracle removes each vendored translation, reruns official `pcal.trans` and MoonBit on the algorithm comment, and checks both generated files with Java TLC. It checks the original vendored translation in Java and checks MoonBit's translation with the native engine. `--pluscal-only` runs the 16-case compiler suite. Results are in `demo/out/pcal-oracle-summary.md` and `demo/out/pcal-oracle-results.json`. [PlusCal case results](docs/conformance.md#3-pluscal-端到端对拍)

## Performance and Peak Memory

`python -u demo/benchmark.py --repeats 5` checks 10,000, 50,000 and 100,000 reachable-state grids plus the 29,923-state RaftLogScale. Every repetition must match the expected verdict, distinct states, generated states and search depth. Pass `--baseline-bin` to include an earlier native release.

Measured on Windows 11, Intel Core Ultra 9 275HX, MoonBit `0.1.20261126` native release and Temurin JDK `17.0.10`. The prior binary was built from `4711168`. Wall time and peak working set are medians of five CLI processes per engine and include startup.

| Workload | Engine | Distinct | Generated | Diameter | Wall time | Generated/s | Peak RSS |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Grid 100x100 | prior moon-tla | 10,000 | 20,001 | 199 | 45.6 ms | 438,564 | 12.6 MiB |
| Grid 100x100 | moon-tla | 10,000 | 20,001 | 199 | 39.8 ms | 502,927 | 12.6 MiB |
| Grid 100x100 | Java TLC | 10,000 | 20,001 | 199 | 740.7 ms | 27,003 | 132.4 MiB |
| Grid 200x250 | prior moon-tla | 50,000 | 100,001 | 449 | 174.2 ms | 573,941 | 29.8 MiB |
| Grid 200x250 | moon-tla | 50,000 | 100,001 | 449 | 148.2 ms | 674,818 | 29.9 MiB |
| Grid 200x250 | Java TLC | 50,000 | 100,001 | 449 | 844.2 ms | 118,463 | 164.8 MiB |
| Grid 400x250 | prior moon-tla | 100,000 | 200,001 | 649 | 359.8 ms | 555,867 | 51.4 MiB |
| Grid 400x250 | moon-tla | 100,000 | 200,001 | 649 | 319.3 ms | 626,336 | 51.5 MiB |
| Grid 400x250 | Java TLC | 100,000 | 200,001 | 649 | 936.0 ms | 213,671 | 187.0 MiB |
| RaftLogScale | prior moon-tla | 29,923 | 143,953 | 22 | 1,504.7 ms | 95,667 | 37.3 MiB |
| RaftLogScale | moon-tla | 29,923 | 143,953 | 22 | 1,182.8 ms | 121,700 | 30.1 MiB |
| RaftLogScale | Java TLC | 29,923 | 143,953 | 22 | 1,202.4 ms | 119,720 | 285.8 MiB |

RaftLogScale took 1,182.8 ms, 21.4% less than the prior release and 1.6% faster than Java TLC. BFS reuses fingerprints of unchanged state values and delays formatting action labels. Function updates share unchanged branches, and symbolic membership handles bounded sequence definitions without materializing the entire family of sets.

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

# Compare the 130 TLA+ and 16 freshly translated PlusCal configurations
python3 demo/verify_tlc.py
```

## Current Scope

- `--max-states` (default 200,000) limits complete `Init` candidates before deduplication and distinct states during BFS. `Init` streams branches and selected finite product domains. Predicates that reject candidates can still require scanning the domain, and expressions outside those streaming paths can still materialize finite sets.
- The checker uses in-memory single-worker BFS. TLC's disk-backed exploration and multi-worker scheduling are outside the benchmark.
- Proof scripts, temporal quantification, and TLC trace aliases remain outside the checker. TLA+ expressions in a generated module are subject to the checker's existing evaluation limits. [Conformance matrix](docs/conformance.md)

## License

Apache-2.0

## License & Third-Party Notices

- Project license: [Apache-2.0](LICENSE)
- Adapted TLA+ example specifications (`demo/specs/`): derived from [`tlaplus/Examples`](https://github.com/tlaplus/Examples) under the MIT License — see [demo/specs/LICENSE](demo/specs/LICENSE).
- Compiled browser bundle (`docs/moon-tla.js`) & `moonbitlang/core` Apache-2.0 §4(d) notices: see [NOTICE](NOTICE), [docs/NOTICE](docs/NOTICE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
