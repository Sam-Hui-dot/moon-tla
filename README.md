# moon-tla

Pure-MoonBit TLA+ distributed protocol model checker, official TLC-compatible engine, native SVG counterexample trace visualizer, and zero-upload browser studio.

- **Zero third-party dependencies** in the root library (`Sam-Hui-dot/moon-tla`), verified across all four MoonBit targets (`wasm`, `wasm-gc`, `js`, `native`) with `--deny-warn`.
- **Zero JVM dependency**: compiles directly to native binaries and browser JS/Wasm for millisecond-scale startup and interactive exploration.
- **Verified against official Java TLC `v1.7.4`** across **42 model configurations**, including 12 configurations from 11 upstream TLA+ Examples models. The oracle checks verdicts, reachable-state counts, search depth, shortest safety trace lengths, and the presence of liveness loops where applicable.
- **Interactive Zero-Upload Browser Studio**: [https://sam-hui-dot.github.io/moon-tla/](https://sam-hui-dot.github.io/moon-tla/) — edit real TLA+ specs in the browser, toggle Symmetry Reduction and one-line protocol defects (Raft split-brain, Two-Phase Commit, Peterson Mutex, Fair Starvation Lasso), and inspect native SVG counterexample timelines and state-space graphs without uploading any files.

## Counterexample Visualization Preview

Running `moon-tla` on `demo/specs/RaftSplitBrainBuggy.tla` (3-node Raft election with the single-vote-per-term guard omitted) detects the shortest 6-step dual-leader counterexample (`ElectionSafety`) and renders native SVGs directly from MoonBit:

![Raft Split-Brain Counterexample Trace](docs/assets/raft-splitbrain-trace.svg)

## Official Java TLC `v1.7.4` Differential Oracle

Run `python demo/verify_tlc.py` to build the native release and check 42 configurations against the official single-worker Java TLC. This includes 30 existing configurations and the 12 rows below. See the [upstream provenance and configuration notes](demo/specs/upstream/README.md).

| Upstream model | Verdict | Distinct states | Generated states | Search depth | Counterexample states |
| --- | --- | ---: | ---: | ---: | --- |
| Chang–Roberts election | Pass | 137 | 227 | 10 | — |
| Dijkstra mutual exclusion | Pass | 660 | 1,322 | 29 | — |
| Dijkstra stabilizing token ring (EWD426) | Pass | 27 | 72 | 1 | — |
| Missionaries and Cannibals | `Solution` invariant violated | 61 | 225 | 12 | 12-state shortest solution |
| Barrier synchronization | Pass | 64 | 194 | 7 | — |
| German cache coherence | Pass | 1,461 | 3,865 | 19 | — |
| Distributed spanning tree | Pass | 1,236 | 10,278 | 5 | — |
| Readers–writers | Pass | 21,527 | 59,674 | 13 | — |
| Coffee Can (100 beans) | Pass | 5,150 | 20,002 | 1 | — |
| Hour Clock | Pass | 12 | 24 | 1 | — |
| Resource allocator | Pass | 400 | 1,633 | 6 | — |
| Chang–Roberts termination check | `Termination` liveness violated | 137 | 227 | 10 | Both report a 4-state lasso with a separate loop closure |

The Missionaries and Cannibals counters describe the prefix explored up to the first violation. Search depth counts the initial layer as 1. For liveness failures the oracle checks the explored graph and a loop witness from each checker. Valid witnesses can have different lengths. The full per-engine results are written to `demo/out/tlc-oracle-summary.md` and `demo/out/tlc-oracle-results.json`.

## Performance and Peak Memory

`python demo/benchmark.py --repeats 5` runs a two-axis wraparound grid at 10,000 and 50,000 reachable states and `RaftLogScale` at 29,923. The script requires matching verdicts, distinct and generated states, and search depth on every repetition. Pass `--baseline-bin` to include a previous native release.

Measured on Windows 11 (build 26200), Intel Core Ultra 9 275HX, MoonBit `0.1.20261126` native release and Temurin JDK `17.0.10`. Each row uses the median of five separate CLI runs, including startup. Throughput is generated states divided by median elapsed time. Peak RSS is the median of each run's peak working set. The prior native binary was built from `eb0316d`.

| Workload | Engine | Distinct | Generated | Diameter | Wall time | Generated/s | Peak RSS |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Grid 100x100 | prior moon-tla | 10,000 | 20,001 | 199 | 68.8 ms | 290,692 | 13.1 MiB |
| Grid 100x100 | moon-tla | 10,000 | 20,001 | 199 | 50.2 ms | 398,520 | 12.6 MiB |
| Grid 100x100 | Java TLC | 10,000 | 20,001 | 199 | 763.1 ms | 26,212 | 124.2 MiB |
| Grid 200x250 | prior moon-tla | 50,000 | 100,001 | 449 | 301.3 ms | 331,912 | 32.1 MiB |
| Grid 200x250 | moon-tla | 50,000 | 100,001 | 449 | 219.5 ms | 455,495 | 29.8 MiB |
| Grid 200x250 | Java TLC | 50,000 | 100,001 | 449 | 921.5 ms | 108,514 | 164.4 MiB |
| RaftLogScale | prior moon-tla | 29,923 | 143,953 | 22 | 1,925.1 ms | 74,778 | 38.3 MiB |
| RaftLogScale | moon-tla | 29,923 | 143,953 | 22 | 1,527.5 ms | 94,240 | 37.3 MiB |
| RaftLogScale | Java TLC | 29,923 | 143,953 | 22 | 1,428.0 ms | 100,811 | 297.7 MiB |

The solver updates an owned partial state in place for deterministic constraints and copies it where branches need independent state. The main BFS reuses the module's variable table for each successor enumeration. Against the prior native build, median elapsed time dropped by about 21–27% and median peak working set dropped by 0.5–2.3 MiB on these cases. Java TLC took less time on `RaftLogScale`.

## Supported TLA+ & TLC Feature Set (`0.4.1`)

See [docs/conformance.md](docs/conformance.md) for the complete TLC semantic conformance matrix and known gaps. Key additions through `0.4.1`:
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
  - Standard `.cfg` directives: `SPECIFICATION`, `INIT`, `NEXT`, `INVARIANT`/`INVARIANTS`, `PROPERTY`/`PROPERTIES`, `CONSTANT`/`CONSTANTS` (scalars, model values, sets, `<-` overrides), `CHECK_DEADLOCK`.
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
  "Sam-Hui-dot/moon-tla@0.2.0",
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

# Compare all 42 model configurations with official Java TLC v1.7.4
python3 demo/verify_tlc.py
```

## Current Scope

- `--max-states` (default 200,000) limits complete `Init` candidates before deduplication and distinct states during BFS. `Init` streams branches and selected finite product domains. Predicates that reject candidates can still require scanning the domain, and expressions outside those streaming paths can still materialize finite sets.
- The checker uses in-memory single-worker BFS. TLC's disk-backed exploration and multi-worker scheduling are outside the benchmark.
- Custom `EXTENDS` modules, high-order operator parameters, temporal quantification, proof scripts, and TLC state/action constraints and trace aliases produce diagnostics. PlusCal sources need an existing TLA+ translation.

## License

Apache-2.0

## License & Third-Party Notices

- Project license: [Apache-2.0](LICENSE)
- Adapted TLA+ example specifications (`demo/specs/`): derived from [`tlaplus/Examples`](https://github.com/tlaplus/Examples) under the MIT License — see [demo/specs/LICENSE](demo/specs/LICENSE).
- Compiled browser bundle (`docs/moon-tla.js`) & `moonbitlang/core` Apache-2.0 §4(d) notices: see [NOTICE](NOTICE), [docs/NOTICE](docs/NOTICE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
