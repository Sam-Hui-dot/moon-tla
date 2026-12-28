# Industrial TLA+ fixtures · Wave 5 T22

The 16 scheduled configurations exercise five systems. The upstream repositories
contain formal models. Passing a finite run makes no claim about all executions
of the corresponding software. The Kafka and BookKeeper models are by Jack
Vanlightly. They are not Apache Software Foundation releases.

## Source and byte audit

| Directory | Pinned repository | License | Cache file in demo/.tlc-cache |
| --- | --- | --- | --- |
| pingcap | [pingcap/tla-plus@da5121c0e04e930360ca9a6efd4c84bc8ce2c0b9](https://github.com/pingcap/tla-plus/tree/da5121c0e04e930360ca9a6efd4c84bc8ce2c0b9) | [Apache-2.0](pingcap/LICENSE) | [da5121c0e04e.zip](https://codeload.github.com/pingcap/tla-plus/zip/da5121c0e04e930360ca9a6efd4c84bc8ce2c0b9) |
| kafka | [vanlightly/kafka-tlaplus@3950008779f5fcc2b35669de2507238422cfeed0](https://github.com/vanlightly/kafka-tlaplus/tree/3950008779f5fcc2b35669de2507238422cfeed0) | [MIT](kafka/LICENSE) | [3950008779f5.zip](https://codeload.github.com/vanlightly/kafka-tlaplus/zip/3950008779f5fcc2b35669de2507238422cfeed0) |
| bookkeeper | [vanlightly/bookkeeper-tlaplus@fe199dc717b5723f5308aca74eda6ab3b03917e5](https://github.com/vanlightly/bookkeeper-tlaplus/tree/fe199dc717b5723f5308aca74eda6ab3b03917e5) | [MIT](bookkeeper/LICENSE) | [fe199dc717b5.zip](https://codeload.github.com/vanlightly/bookkeeper-tlaplus/zip/fe199dc717b5723f5308aca74eda6ab3b03917e5) |
| cosmos | [Azure/azure-cosmos-tla@a8357c9c0a8d0ed710c68a64bc3a9ed0dc860a8a](https://github.com/Azure/azure-cosmos-tla/tree/a8357c9c0a8d0ed710c68a64bc3a9ed0dc860a8a) | [MIT](cosmos/LICENSE) | [a8357c9c0a8d.zip](https://codeload.github.com/Azure/azure-cosmos-tla/zip/a8357c9c0a8d0ed710c68a64bc3a9ed0dc860a8a) |

Save the four linked ZIP archives under the indicated filenames. Keep the
[Examples archive](../upstream/README.md) in the same cache. From the root run
`python demo/audit_upstream.py`. The audit checks each Git archive's commit
comment, file paths and exact bytes against the eight modules, nine upstream
configurations and four licenses. [The inventory](../../industrial_sources.json)
also records SHA-256 for the nine local configurations. Git text conversion is
disabled in this directory. The receipt separately hashes this local guide.
`demo/.moonignore` excludes this corpus from the Mooncakes package.

## Java TLC v1.7.4 and Native release

Run `python demo/verify_tlc.py`. Each row uses one TLC worker. D/G/H are
distinct states, generated states and search depth at termination. W counts
states including the initial state. The last column counts full valuations
and distinct directed edges. The six early safety stops have a second exhaustive
pass with the same constants, Init, Next and constraints, with invariants and
deadlock stopping disabled in a temporary configuration. Their first-pass
counters are deliberately kept separate. Neither engine exports a full graph
for the two largest runs.

| ID | Module | Configuration | Source | Verdict | D / G / H | W | Full states / edges |
| --- | --- | --- | --- | --- | ---: | ---: | ---: |
| MergeHistory | [FastAddIndexMergeHistory](pingcap/DDL/FastAddIndexMergeHistory.tla) | [FastAddIndexMergeHistory.cfg](pingcap/DDL/FastAddIndexMergeHistory.cfg) | upstream | `DEADLOCK` | 18 / 18 / 2 | 2 | 18 / 9 |
| MergeLegacy | [FastAddIndexMergeHistory](pingcap/DDL/FastAddIndexMergeHistory.tla) | [FastAddIndexMergeHistoryLegacyWitness.cfg](pingcap/DDL/FastAddIndexMergeHistoryLegacyWitness.cfg) | upstream | `INVARIANT:SkippedHistoryRetired` | 10 / 10 / 2 | 2 | 18 / 9 |
| Rollback | [FastAddIndexRollback](pingcap/DDL/FastAddIndexRollback.tla) | [FastAddIndexRollback.cfg](pingcap/DDL/FastAddIndexRollback.cfg) | upstream | `DEADLOCK` | 77 / 117 / 15 | 14 | 79 / 108 |
| DoubleConversion | [FastAddIndexRollback](pingcap/DDL/FastAddIndexRollback.tla) | [FastAddIndexRollbackDoubleConversionWitness.cfg](pingcap/DDL/FastAddIndexRollbackDoubleConversionWitness.cfg) | upstream | `INVARIANT:FirstTransitionStable` | 3 / 3 / 3 | 3 | 95 / 140 |
| LegacyPhase | [FastAddIndexRollback](pingcap/DDL/FastAddIndexRollback.tla) | [FastAddIndexRollbackLegacyPhaseWitness.cfg](pingcap/DDL/FastAddIndexRollbackLegacyPhaseWitness.cfg) | upstream | `INVARIANT:CurrentRollbackStartsDeleteOnly` | 2 / 2 / 2 | 2 | 41 / 52 |
| IndexSmoke | [FastAddIndex](pingcap/DDL/FastAddIndex.tla) | [FastAddIndexSmoke.cfg](pingcap/DDL/FastAddIndexSmoke.cfg) | upstream | `OK` | 560 / 2207 / 34 | — | 560 / 1333 |
| ResolvedTS | [MC](pingcap/ResolvedTS/MC.tla) | [BoundedOneKey.cfg](pingcap/ResolvedTS/BoundedOneKey.cfg) | local | `OK` | 6092 / 19310 / 22 | — | 6092 / 10922 |
| LedgerChaining | [LedgerChaining](bookkeeper/LedgerChaining.tla) | [LedgerChaining.cfg](bookkeeper/LedgerChaining.cfg) | upstream | `OK` | 375963 / 2207914 / 40 | — | — |
| KafkaLive | [consumer_group_protocol](kafka/groupprotocol/consumergroup/consumer_group_protocol.tla) | [BoundedLive.cfg](kafka/groupprotocol/consumergroup/BoundedLive.cfg) | local | `OK` | 7 / 17 / 7 | — | 7 / 7 |
| KafkaPair | [consumer_group_protocol](kafka/groupprotocol/consumergroup/consumer_group_protocol.tla) | [BoundedPair.cfg](kafka/groupprotocol/consumergroup/BoundedPair.cfg) | local | `OK` | 997 / 3849 / 19 | — | 997 / 2720 |
| KafkaStale | [consumer_group_protocol](kafka/groupprotocol/consumergroup/consumer_group_protocol.tla) | [BoundedStale.cfg](kafka/groupprotocol/consumergroup/BoundedStale.cfg) | local | `INVARIANT:NoIllegalState` | 136 / 396 / 7 | 7 | 355 / 749 |
| KafkaStaleLive | [consumer_group_protocol](kafka/groupprotocol/consumergroup/consumer_group_protocol.tla) | [BoundedStaleLive.cfg](kafka/groupprotocol/consumergroup/BoundedStaleLive.cfg) | local | `LIVENESS:GroupStabilizes` | 355 / 1232 / 17 | 8 @ 8 | 355 / 749 |
| KafkaOffload | [consumer_group_protocol](kafka/groupprotocol/consumergroup/consumer_group_protocol.tla) | [BoundedOffload.cfg](kafka/groupprotocol/consumergroup/BoundedOffload.cfg) | local | `OK` | 19489 / 101119 / 27 | — | — |
| CosmosEventual | [swscop](cosmos/scenario1/swscop.tla) | [BoundedEventual.cfg](cosmos/scenario1/BoundedEventual.cfg) | local | `OK` | 623 / 623 / 34 | — | 623 / 622 |
| CosmosStrong | [swscop](cosmos/scenario1/swscop.tla) | [BoundedStrong.cfg](cosmos/scenario1/BoundedStrong.cfg) | local | `OK` | 26 / 26 / 26 | — | 26 / 25 |
| CosmosSession | [swscop](cosmos/scenario1/swscop.tla) | [BoundedSession.cfg](cosmos/scenario1/BoundedSession.cfg) | local | `OK` | 26 / 26 / 26 | — | 26 / 25 |

### Bounds and interpretation

- **TiDB DDL** uses all six original configurations. MergeLegacy retains a
  skipped temporary record after the merge (the cleanup behavior described
  in the source for TiDB #74429). DoubleConversion loses the first schema
  version. LegacyPhase goes directly to DeleteReorganization. The two
  DEADLOCK results end at the model's terminal done/Done phases with no
  enabled Next transition. They do not establish a database outage.
- **TiKV ResolvedTS** uses the original MC wrapper and ResolvedTS module.
  [MC.cfg](pingcap/ResolvedTS/MC.cfg) is archived, outside the 16 runs.
  The two-key run exceeded a 25-second TLC probe. BoundedOneKey sets RM
  directly to {k1} in place of the two-key operator substitution, retains
  the nextTS < 106 constraint, all three invariants and ResolveLiveness.
- **Kafka Consumer Group** uses the 1,717-line KIP-848/KIP-1082 model.
  Live, Pair and Offload use one topic with one partition, no crashes
  or perturbations, fixed metadata, Any assignment and both fixes enabled.
  Live checks ten invariants and six temporal/action properties on one client,
  following the upstream cg_basic_liveness settings with smaller bounds.
  Pair and Offload check ten invariants on two clients, varying only
  OffloadAssignor. The two Issue #2 runs below change the fault budget and disable one fix.
- **BookKeeper** uses the original three-client LedgerChaining configuration
  with LedgerLimit (md_next_lid < 4). Its search exceeds the CLI default.
  The harness sets the limit above the reviewed distinct count. Java resolves
  SequencesExt from the existing pinned CommunityModules library.
- **Cosmos DB** uses the upstream scenario1 translation and local one-client
  configurations with K=1. Eventual allows four operations, Strong and Session
  allow three. Each checks the matching invariant with terminal deadlock
  checking disabled. This is a TLA+ run of the existing translation.

### Kafka Issue #2 and the fairness witness

The [original two-client configuration](kafka/groupprotocol/consumergroup/cg_issue2_stale_fenced_crash.cfg)
is archived byte-for-byte. It models the missing STALE guard in
`AbstractMembershipManager.transitionToFenced()` described by the upstream
author. TLC found the first error in about 1.8 s. Exhausting the relation with
early stops disabled exceeded 25 s. On the original first-error run both
engines saw 2,883 distinct states and a seven-state witness, but generated
13,574 (TLC) and 13,046 (T21) states. This run is excluded from strict totals.

KafkaStale restricts Clients to {c1}, retains the ten invariants, one topic
and partition, two perturbations, zero crashes, fixed metadata, inline Any
assignment, FixOwnedPartitionsReport=TRUE and FixStaleFencedTransition=FALSE.
The coordinator expires the member. A later heartbeat receives UnknownMemberId.
The poll timer expires before delivery, changing Reconciling to Stale. Handling
the pending response reaches IllegalState at state 7.

KafkaStaleLive uses the same constants with the upstream LivenessSpec and
its weak fairness clauses. It checks only GroupStabilizes (`<>[]Converged`)
and disables deadlock stopping. After the fenced callback completes, state 8
still has IllegalState. No explicit transition is enabled. The implicit
stutter allowed by the specification is fair and never converges. Both
exhaustive runs give 355 / 1,232 / 17. The 749 explicit edges exclude the
implicit loop. This pair tests the same model defect from two perspectives.
It does not establish the status of any deployed Kafka version.

### Witnesses and diagnostics

For every industrial failure the verifier exports ITF and runs CLI replay
through `validate_trace_sources`. An invariant must fail at the expected last
state under the original configuration. Removing only that invariant must
then allow the entire path. Both the native and Java paths must start in the
initial set, follow the common graph and end at the same valuation. Terminal
deadlock and terminal stutter endpoints must have no outgoing edge. For the
lasso, Native JSON repeats state 8 as step 9. ITF stores eight states and
zero-based loop 7. Replay permits stuttering for this bracketed relation.
The graph check separately requires every prefix edge to be explicit and
checks the shortest distance to the common endpoint. TLC and moon-tla check
the temporal property. ITF replay itself checks transition legality.

Run `python demo/verify_diagnostics.py` for action coverage parity, all 16
configured lint checks, both archived configurations and a direct library
check. The full archive survey is described in the [conformance notes](../../../docs/conformance.md#t22).
