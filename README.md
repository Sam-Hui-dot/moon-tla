# moon-tla

Pure-MoonBit TLA+ distributed protocol model checker, official TLC-compatible engine, native SVG counterexample trace visualizer, and zero-upload browser studio.

- **Zero third-party dependencies** in the root library (`Sam-Hui-dot/moon-tla`), verified across all four MoonBit targets (`wasm`, `wasm-gc`, `js`, `native`) with `--deny-warn`.
- **Zero JVM dependency**: compiles directly to native binaries and browser JS/Wasm for millisecond-scale startup and interactive exploration.
- **Verified against official Java TLC `v1.7.4`** (`tlaplus/tlaplus` `tla2tools.jar`): **30/30** unmodified distributed protocol `.tla` + `.cfg` specs — including `TwoPhaseRefinement` (`INSTANCE TCommit WITH rmState <- rmState` refinement mapping), general nested LTL (`ComplexLtlNested` & `ComplexLtlBuggy` via GPVW Generalized Büchi Automaton), `RaftLogScale` (**29,923 distinct states / 143,953 generated states**), Single-Decree Synod Paxos (`PaxosConsensus` 3,921 states & `PaxosSym` `3,921 -> 857`), `RaftElectionSym` (`282 -> 56`), `LeaderLease`, `BakeryScale`, `EWD840` (`<>[]`), `ChandyLamport`, `BagsDemo`, and `SlidingWindow` — match exact verdict, exact distinct state counts, exact BFS diameters, and exact shortest counterexample/lasso traces.
- **Interactive Zero-Upload Browser Studio**: [https://sam-hui-dot.github.io/moon-tla/](https://sam-hui-dot.github.io/moon-tla/) — edit real TLA+ specs in the browser, toggle Symmetry Reduction and one-line protocol defects (Raft split-brain, Two-Phase Commit, Peterson Mutex, Fair Starvation Lasso), and inspect native SVG counterexample timelines and state-space graphs without uploading any files.

## Counterexample Visualization Preview

Running `moon-tla` on `demo/specs/RaftSplitBrainBuggy.tla` (3-node Raft election with the single-vote-per-term guard omitted) detects the shortest 6-step dual-leader counterexample (`ElectionSafety`) and renders native SVGs directly from MoonBit:

![Raft Split-Brain Counterexample Trace](docs/assets/raft-splitbrain-trace.svg)

## Official Java TLC `v1.7.4` Differential Oracle (`30/30` Exact Match)

All 30 specifications in `demo/specs/` are executed unmodified by both Native `moon-tla` (`--release`) and official Java `tlc2.TLC` (`tla2tools.jar v1.7.4`, `-workers 1` deterministic BFS) in `demo/verify_tlc.py` and in GitHub Actions CI:

| Protocol (Highlights from 30/30 Suite) | Verdict (Both) | Distinct States (`moon-tla` / TLC) | Diameter (`moon-tla` / TLC) | Trace / Lasso | Native `moon-tla` | JVM `TLC v1.7.4` | Ratio |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `RaftLogScale` (Large-Scale Consensus) | `OK` | **29,923 / 29,923** | 22 / 22 | — | 1,814.9 ms | 1,302.3 ms | 0.7x |
| `PaxosConsensus` (Synod Paxos) | `OK` | **3,921 / 3,921** | 17 / 17 | — | **527.3 ms** | 996.9 ms | **1.9x** |
| `PaxosSym` (`SYMMETRY`) | `OK` | **857 / 857** | 17 / 17 | — | **322.1 ms** | 837.7 ms | **2.6x** |
| `TwoPhaseRefinement` (`INSTANCE WITH`) | `OK` | **288 / 288** | 11 / 11 | — | **30.7 ms** | 741.3 ms | **24.2x** |
| `TwoPhaseSym` (`SYMMETRY`) | `OK` | **80 / 80** | 11 / 11 | — | **20.5 ms** | 728.3 ms | **35.6x** |
| `RaftElection` / `RaftElectionSym` | `OK` | 282 / 56 | 8 / 8 | — | **28.5 / 22.4 ms** | 756.8 / 725.0 ms | **26.5x / 32.3x** |
| `RaftSplitBrainBuggy` | `INVARIANT:ElectionSafety` | 597 / 597 | — | 7 states | **32.1 ms** | 731.1 ms | **22.8x** |
| `BakeryScale` (3-Process Bakery) | `OK` | 200 / 200 | 18 / 18 | — | **21.6 ms** | 743.5 ms | **34.4x** |
| `ComplexLtlNested` (GPVW GBA LTL) | `OK` | 5 / 5 | 5 / 5 | — | **13.9 ms** | 711.3 ms | **51.2x** |
| `ComplexLtlBuggy` (GPVW GBA Lasso) | `LIVENESS:NeverStaysHigh` | 2 / 2 | — | 4 states (loop@1) | **13.8 ms** | 716.9 ms | **51.9x** |
| `StarvationBuggy` (Per-Action `WF`) | `LIVENESS:StarvationFree` | 8 / 8 | — | 5 states (loop@2) | **15.1 ms** | 715.8 ms | **47.4x** |
| `StabilityBuggy` (`<>[]` Stability) | `LIVENESS:EventuallyAlwaysWarm` | 2 / 2 | — | 4 states (loop@2) | **14.9 ms** | 681.3 ms | **45.6x** |
| **Total (All 30/30 Specs)** | **30/30 EXACT** | **30/30 EXACT** | **EXACT** | **EXACT** | **3,212.0 ms** | **22,649.0 ms** | **7.1x faster** |

*Measurement note: Wall-clock timings were recorded on Windows (JDK 17 vs MoonBit native release) and reflect end-to-end single-invocation CLI execution; on small-to-medium state spaces (including 3,921-state `PaxosConsensus`) native `moon-tla` is 1.9x–57x faster than JVM TLC, while on 29,923-state / 143,953-generated-state `RaftLogScale` JIT-compiled Java TLC runs at `1.30s` vs native `moon-tla`'s `1.81s`.*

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

# Run official Java TLC v1.7.4 differential oracle across all 11 specs
python3 demo/verify_tlc.py
```

## Current Scope & Roadmap

Current `0.1.0` scope boundaries:
- Explicit-state BFS in memory (`max_states` configurable, default `200,000`); symmetry reduction (`SYMMETRY Permutations(S)`) is parsed in `.cfg` but not yet applied during state canonicalization.
- Temporal properties cover `[]P`, `<>P`, `P ~> Q`, and `[](P => <>Q)` with weak fairness on `Next`; arbitrary nested Buchi LTL formulas and per-action `SF_v(A)` fairness constraints are planned for `0.2.0`.
- `INSTANCE ... WITH ...` multi-module imports, `RECURSIVE` operators, and PlusCal translation are planned for `0.2.0`–`0.3.0`.

Planned milestones:
- `0.2.0`: Symmetry reduction (`Permutations(S)`), per-action weak/strong fairness liveness parity with Java TLC, and `RECURSIVE` operators.
- `0.3.0`: PlusCal-to-TLA+ compiler frontend and `moon prove` verification of core canonical-set and fingerprinting invariants.
- `0.4.1`: Official `tlaplus/Examples` 25+ protocol regression suite, bit-packed state storage, and reusable GitHub Action (`action.yml`).

## License

Apache-2.0

## License & Third-Party Notices

- Project license: [Apache-2.0](LICENSE)
- Adapted TLA+ example specifications (`demo/specs/`): derived from [`tlaplus/Examples`](https://github.com/tlaplus/Examples) under the MIT License — see [demo/specs/LICENSE](demo/specs/LICENSE).
- Compiled browser bundle (`docs/moon-tla.js`) & `moonbitlang/core` Apache-2.0 §4(d) notices: see [NOTICE](NOTICE), [docs/NOTICE](docs/NOTICE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
