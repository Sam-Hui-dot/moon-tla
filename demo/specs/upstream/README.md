# Upstream TLA+ Examples

The 216 example `.tla` files in this directory are byte-for-byte copies from [tlaplus/Examples at `efba04f0a2b0bafea3959d7564c0a3d4019b1cea`](https://github.com/tlaplus/Examples/tree/efba04f0a2b0bafea3959d7564c0a3d4019b1cea/specifications). The upstream [LICENSE.md](https://github.com/tlaplus/Examples/blob/efba04f0a2b0bafea3959d7564c0a3d4019b1cea/LICENSE.md) is the default, with the byihive exception below and [BSD-2-Clause](MCKVsnap/LICENSE) for `MCKVsnap/ClientCentric.tla`. The MIT text and copyright notice are reproduced in [../LICENSE](../LICENSE). The source files retain their original authorship comments and headers.

**byihive vouchers** — Copyright (c) 2018, Backyard Innovations Pte. Ltd., Singapore. The following nine modules and one original configuration are covered by the [Apache License 2.0](LICENSE-byihive) (Apache-2.0). The license is stored at `demo/specs/upstream/LICENSE-byihive`.

- `VoucherLifeCycle/VoucherLifeCycle.tla`
- `VoucherLifeCycle/VoucherLifeCycle.cfg`
- `VoucherIssue/VoucherIssue.tla`
- `VoucherIssue/VoucherLifeCycle.tla`
- `VoucherTransfer/VoucherTransfer.tla`
- `VoucherTransfer/VoucherLifeCycle.tla`
- `VoucherRedeem/VoucherRedeem.tla`
- `VoucherRedeem/VoucherLifeCycle.tla`
- `VoucherCancel/VoucherCancel.tla`
- `VoucherCancel/VoucherLifeCycle.tla`

| Local model | Path under upstream `specifications/` | Configuration |
| --- | --- | --- |
| `MCChangRoberts` | `chang_roberts/{MCChangRoberts,ChangRoberts}.tla` | Original. Local `Termination.cfg` also checks the original termination formula and is expected to produce a lasso. |
| `DijkstraMutex` | `dijkstra-mutex/DijkstraMutex.tla` | Local two-process safety model with the original mutual-exclusion invariant. |
| `TokenRing` | `ewd426/TokenRing.tla` | Local 3-node, 3-value model for the original type and stabilization checks. The original `Alias` operator projects the debugger state. The oracle removes the display directive from the temporary Java v1.7.4 configuration. |
| `MissionariesAndCannibals` | `MissionariesAndCannibals/MissionariesAndCannibals.tla` | Original, including the solution as an expected invariant violation. |
| `Barrier` | `barriers/Barrier.tla` | Original, including the action property. |
| `GermanControl` | `GermanProtocol/GermanControl.tla` | Local two-node model checking type and coherence on the base module. The upstream wrapper's refinement and symmetry checks are outside this case. |
| `SpanTree` | `SpanningTree/SpanTree.tla` | Original five-node model with safety and liveness properties. |
| `ReadersWriters` | `ReadersWriters/ReadersWriters.tla` | Local configuration mirrors the upstream three-actor `MC.tla` wrapper's constants and checks. |
| `CoffeeCan` | `CoffeeCan/CoffeeCan.tla` | Original `CoffeeCan100Beans.cfg` copied as `CoffeeCan.cfg`. |
| `HourClock` | `SpecifyingSystems/HourClock/HourClock.tla` | Original 12-hour model. |
| `SimpleAllocator` | `allocator/SimpleAllocator.tla` | Original, including the return, allocation, and recurring-satisfaction checks. |
| `CigaretteSmokers` | `CigaretteSmokers/CigaretteSmokers.tla` | Original and variants of the ingredient and offer sets. |
| `DieHard` | `DieHard/DieHard.tla` | Original shortest-solution case and a full safety run. |
| `MCDieHarder` | `DieHard/{MCDieHarder,DieHarder}.tla` | Original and alternative target volumes using the same jug capacities. |
| `DiningPhilosophers` | `DiningPhilosophers/DiningPhilosophers.tla` | Original and philosopher counts from two through seven. |
| `DiningPhilosophersPCal` | `DiningPhilosophers/DiningPhilosophersPCal.tla` | Original fair PlusCal translation and philosopher counts from two through seven. |
| `Chameneos` | `Chameneos/Chameneos.tla` | Original and different meeting limits and population sizes. |
| `MCMajority` | `Majority/{MCMajority,Majority}.tla` | Original and sequence-length bounds from one through six. |
| `TCommit` | `transaction_commit/TCommit.tla` | Original and resource-manager counts from one through five. |
| `TwoPhase` | `transaction_commit/{TwoPhase,TCommit}.tla` | Original and resource-manager counts from one through five. |
| `abstract` | `SpecificationRefinement/abstract.tla` | Original abstract atomic-increment model. |
| `AsynchInterface` | `SpecifyingSystems/AsynchronousInterface/AsynchInterface.tla` | Original and other data-domain sizes. |
| `Channel` | `SpecifyingSystems/AsynchronousInterface/Channel.tla` | Original and other data-domain sizes. |
| `ABCorrectness` | `SpecifyingSystems/TLC/ABCorrectness.tla` | Original and other data-domain sizes for the abstract alternating-bit protocol. |
| `MCAlternatingBit` | `SpecifyingSystems/TLC/{MCAlternatingBit,AlternatingBit,ABCorrectness}.tla` | Local safety configurations use the original queue constraint with different data domains and queue bounds. |
| `MCInternalMemory` | `SpecifyingSystems/CachingMemory/{MCInternalMemory,InternalMemory,MemoryInterface}.tla` | Original and smaller processor, address, and value domains. |
| `MCLamportMutex` | `lamport_mutex/{MCLamportMutex,LamportMutex}.tla` | Local runs retain the original operator override and clock constraint with smaller process and clock bounds. |
| `ACP_NB_TLC` | `acp/{ACP_NB_TLC,ACP_NB,ACP_SB}.tla` | Original non-blocking atomic commit model and a one-participant configuration. |
| `ACP_SB_TLC` | `acp/{ACP_SB_TLC,ACP_SB}.tla` | Original blocking atomic commit model and smaller participant sets. |
| `MCInnerFIFO` | `SpecifyingSystems/FIFO/{MCInnerFIFO,InnerFIFOInstanced}.tla` | Original refinement model and queue bound. |
| `MC` (Single Lane Bridge) | `SingleLaneBridge/{MC,SingleLaneBridge}.tla` | Original traffic and crossing properties. |
| `MCInnerSequential` | `SpecifyingSystems/AdvancedExamples/{MCInnerSequential,InnerSequential,RegisterInterface}.tla` | Original bounded queue configuration, data invariant and response property. |
| `HourClock2` | `SpecifyingSystems/HourClock/{HourClock2,HourClock}.tla` | Original clock safety model. |

## T4 additions

| Local model | Path under upstream specifications | Configurations | Checks and bounds |
| --- | --- | ---: | --- |
| `Paxos` | `Paxos/{Paxos,Voting,Consensus}.tla` | 11 | Safety models with finite acceptors, values, quorums and ballots. |
| `Voting` | `Paxos/{Voting,Consensus}.tla` | 9 | Finite ballots and values checking the original invariant. |
| `Consensus` | `Paxos/Consensus.tla` | 6 | Value domains checking the invariant and fair progress. |
| `MCBakery` | `Bakery-Boulangerie/{MCBakery,Bakery}.tla` | 3 | Inductive checks with the upstream finite Nat override. |
| `MCBoulanger` | `Bakery-Boulangerie/{MCBoulanger,Boulanger}.tla` | 6 | Bounded tickets with the upstream state constraint. |
| `EWD840` | `ewd840/{EWD840,SyncTerminationDetection}.tla` | 4 | Ring sizes checking type, termination detection, inductiveness and liveness. |
| `SyncTerminationDetection` | `ewd840/SyncTerminationDetection.tla` | 6 | Ring sizes checking detection, quiescence and liveness. |
| `AsyncTerminationDetection` | `ewd998/AsyncTerminationDetection.tla` | 4 | Ring sizes with the pending-message constraint, safety and liveness. |
| `EWD998` | `ewd998/{EWD998,AsyncTerminationDetection}.tla` | 2 | One- and two-node bounded rings checking the original safety invariants. |
| `EWD998PCal` | `ewd998/{EWD998PCal,EWD998,AsyncTerminationDetection}.tla` | 2 | One- and two-node checks of the upstream generated translation and message bags. |
| `KeyValueStore` | `KeyValueStore/KeyValueStore.tla` | 8 | Key, value and transaction domains checking types and lifecycle. |
| `Prisoner` | `Prisoners_Single_Switch/Prisoner.tla` | 8 | Population and initial lamp knowledge, with termination. |
| `Prisoners` | `Prisoners/Prisoners.tla` | 6 | Populations checking safety, counting and liveness. |
| `FastPaxos` | `SimplifiedFastPaxos/{FastPaxos,Paxos}.tla` | 5 | Replica and value domains checking type, nontriviality and consistency. |
| `PaxosCommit` | `transaction_commit/{PaxosCommit,TCommit,TwoPhase}.tla` | 2 | One and two resource managers with a one-acceptor majority and two ballots. |

## T5 additions

| Local model | Path under upstream specifications | Configurations | Checks and bounds |
| --- | --- | ---: | --- |
| Simple | TeachingConcurrency/Simple.tla | 5 | N from 1 through 5, with the original correctness, type and inductive invariants. |
| SimpleRegular | TeachingConcurrency/SimpleRegular.tla | 8 | N from 1 through 8, with the original regular-register invariants. N=8 uses a 400,000-state CLI limit and reaches 277,726 states. |
| Lock | locks_auxiliary_vars/Lock.tla | 1 | Original abstract mutual-exclusion lock and its state invariants. |
| Peterson | locks_auxiliary_vars/{Peterson,Lock}.tla | 1 | Original safety, induction and auxiliary-variable refinement configuration. |
| MCTwoPhase | TwoPhase/{MCTwoPhase,TwoPhase,Alternate}.tla | 1 | Original small two-phase commit/alternation refinement model and invariant. |
| MCFlashWithMutex | FlashProtocol/{MCFlashWithMutex,FlashWithMutex}.tla | 12 | Original symmetry-enabled safety and fair liveness configurations, plus five node/data bounds for each. |
| MCFindHighest | LearnProofs/{MCFindHighest,FindHighest}.tla | 5 | Original search and induction checks with finite sequence lengths and values. |

T5 adds 12 verbatim TLA+ files and 8 verbatim upstream configurations. The other 25 configurations vary parameters while keeping the original operators under test. Use the two FlashProtocol upstream configurations for the original parameter bounds. The new models are checked against Java TLC v1.7.4 for verdict, distinct states, generated states and depth.

The tree contains 230 TLA+ files. Of these, 216 are byte-for-byte Examples sources, nine are in `_libraries`, and five are copies of CommunityModules dependencies next to the EWD998 and EWD998PCal models. The `_libraries` directory contains 11 files including its two license notices. Of the 595 configuration files, 69 are byte-for-byte copies from Examples.

The TLA+ oracle covers 568 configurations across 113 upstream entries, including one MCCRDT case checked with an equivalent finite Java relation. It compares full assignments, initial states, and directed edges in 296 configurations across T4, T7, T8, T11, T12, T13, T14, T15, T16, T17, T18 and T20. Local configurations select and bound operators while preserving the example sources.

The `_libraries` directory supplies pinned CommunityModules source and the proof library modules used by Java SANY. The runnable EWD998 directories include the relevant CommunityModules source alongside the example modules. [Library origins and licenses](../../../THIRD_PARTY_NOTICES.md#3-conformance-library-sources)

## T6 additions

| Local model | Path under upstream specifications | Configurations | Checks and bounds |
| --- | --- | ---: | --- |
| `MCBinarySearch` | `LoopInvariance/{MCBinarySearch,BinarySearch}.tla` | 16 | Four value-domain sizes by four sequence-length bounds, with the original result, type and inductive invariants and termination property. |
| `MCDistributedReplicatedLog` | `FiniteMonotonic/{MCDistributedReplicatedLog,DistributedReplicatedLog}.tla` | 12 | Two or three servers, one or two values, lag one through three. Checks the original type and bounded-lag invariants and prefix-removing view. |
| `MCtcp` | `tcp/{MCtcp,tcp}.tla` | 1 | Verbatim TLC configuration including type, inductive and temporal checks, the retransmission state constraint and the active-open action constraint. |
| `Queens` | `N-Queens/Queens.tla` | 7 | Board sizes one through four for safety and fair termination, plus three `NoSolutions` cases. |
| `MCEcho` | `echo/{MCEcho,Echo,Relation}.tla` | 2 | Verbatim upstream complete-graph configuration and a local configuration using the original `R2` connected-graph choice. |
| `EWD687aPlusCal` | `ewd687a/EWD687aPlusCal.tla` | 4 | Queue bounds one through four, with the original predicates and liveness property. |
| `Slush` | `SlushProtocol/Slush.tla` | 4 | One through four iterations of the original two-node model, with the type invariant. |

The seven additional `.tla` files and the TCP and Echo upstream configurations are byte-for-byte copies. Echo, EWD687aPlusCal and Slush also run through the fresh translation oracle. Echo compares moon-tla’s built-in relation operators against the original MIT-licensed `Relation.tla` used by Java TLC. TLC reads the pinned MIT-licensed `SequencesExt` and `FiniteSetsExt` sources in `_libraries`. T6's replicated-log configurations check safety. T7 also checks the original action-liveness property. The original BinarySearch configuration can enumerate more than 50,000 functions.

## T7 additions

| Local model | Path under upstream specifications | Oracle configurations | Checks and bounds |
| --- | --- | ---: | --- |
| MCDistributedReplicatedLog | FiniteMonotonic/{MCDistributedReplicatedLog,DistributedReplicatedLog}.tla | 2 added/updated | Original configuration checks AllExtending and the expected InSync violation. AllExtending.cfg isolates the action-liveness property. Both graph exports agree. |
| MCInnerSerial | SpecifyingSystems/AdvancedExamples/{MCInnerSerial,InnerSerial,RegisterInterface,SerialMemory}.tla | 1 | One process, two values, queue bound one. Retains the original Nat override and data and response properties. The original two-process cfg is also preserved. |
| MCCRDT | FiniteMonotonic/{MCCRDT,CRDT}.tla | 1 | Two nodes, original constraint and convergence property. The Java reference models the intermediate counters explicitly. The original three-node cfg is preserved. |
| APTokenRing | ewd426/{APTokenRing,TokenRing}.tla | 2 | Verbatim six-node configuration and a three-node variant. |
| bcastFolklore | bcastFolklore/bcastFolklore.tla | 1 | Three correct processes, retaining all four source properties. Original Byzantine configuration preserved. |
| cf1s_folklore | cf1s-folklore/cf1s_folklore.tla | 1 | Three correct processes, retaining both source properties. Original Byzantine configuration preserved. |
| good | SpecificationRefinement/{good,bad,abstract}.tla | 1 | Verbatim configuration checks both refinement mappings of the lock-based counter. |

T7 adds 13 verbatim TLA+ files. The Java TLC v1.7.4 release rejects native action composition. The MCCRDT oracle checks that release diagnostic, then compares the original moon-tla run with a finite Java reference generated in a temporary directory. The two-node comparison includes the complete state graph and search counters. [T7 semantics and measurements](../../../docs/conformance.md#11-t7-action-temporal-formulas-and-fairness)

## T8 additions

| Entry | Files under upstream `specifications/` (module names) | Runs | Model and checks |
| --- | --- | ---: | --- |
| nbacc_ray97 | `nbacc_ray97/nbacc_ray97` | 2 | Raynal crash-tolerant atomic commitment, N = 1–2. Checks TypeOK. |
| nbacg_guer01 | `nbacg_guer01/nbacg_guer01` | 2 | Guerraoui atomic commitment with failure detectors, N = 1–2. Checks TypeOK, agreement, both validity properties and termination. |
| SchedulingAllocator | `allocator/SchedulingAllocator` | 8 | One to three clients and resources, excluding 3 × 3. Checks all three original invariants and three progress properties. |
| MCGermanCMPWithMutex | `GermanProtocol/{MCGermanCMPWithMutex,GermanCMPWithMutex}` | 3 | One to three concrete nodes and the abstract Other node. Includes symmetry, coherence and Lemma_1. |
| MCGermanControl | `GermanProtocol/{MCGermanControl,GermanControl,GermanCMPWithMutex}` | 2 | Two or three nodes, coherence and refinement to the CMP abstraction. |
| MCGermanData | `GermanProtocol/{MCGermanData,GermanData,GermanControl}` | 6 | One or two nodes and one to three data values. All seven invariants and the data-erasure refinement. |
| MCReachable | `MisraReachability/{MCReachable,Reachable,Reachability}` | 2 | Two or three nodes, all five invariants and termination. |
| MCParReach | `MisraReachability/{MCParReach,ParReach,Reachable,Reachability}` | 6 | Two or three nodes and one to three workers. Checks Inv and Termination. |

All 18 added module copies and eight original configurations retain the upstream bytes. The Raynal and CMP primary configurations run directly. The other six originals are archived under each entry’s `original/` directory, outside the top-level cfg glob. Local configurations bound constants and choose existing properties. The German refinement runs use the full graph on both sides because moon-tla disables symmetry with properties. The Misra models retain the original choice of a successor function with two outgoing neighbours per node. They do not enumerate all graphs. T8 used Termination in the parallel checks. T11 adds separate refinement configurations below.

Run `python demo/audit_upstream.py` to scan file headers and check license files and attribution. The source check uses `demo/.tlc-cache/Examples-<revision>.zip` by default. Alternatively, run `python demo/audit_upstream.py PATH_TO_ZIP` with the [pinned archive](https://github.com/tlaplus/Examples/archive/efba04f0a2b0bafea3959d7564c0a3d4019b1cea.zip) to check the archive revision, source bytes, library copies and inventory. Counts include repeated source files in independently runnable model directories.

## T11 refinement

The ten additional configurations retain all upstream modules and existing configurations. Each run compares the verdict, distinct and generated counts, search depth, every state assignment, initial states and directed edges.

- `MCParReach/RefinesN{2,3}P{1,2,3}.cfg` uses the same bounds and successor choice as the six Termination runs. Each checks Inv and Refines, including the weak fairness of the sequential Next action. The four-node original stays in `original/MCParReach.cfg`. All six also run through fresh PlusCal translation.
- `EWD840/TDSpecN{1,2,3,4}.cfg` keeps the existing invariants and checks TD!Spec, including weak fairness of DetectTermination. The four Liveness configurations still run.

## T12 additions

All 18 added module files come from the same pinned archive. The primary MCConsensus and LiveHourClock configurations are verbatim. The remaining 42 local configurations bind parameters and select named checks. The 16 graph comparisons are a subset of these 44 runs.

| Entry | Source under `specifications/` | Runs | Graphs | Bounds and checks |
| --- | --- | ---: | ---: | --- |
| MCConsensus | `Paxos/{MCConsensus,Consensus}.tla` | 3 | 1 | Inductiveness of Inv starting from all IInv states for 2, 3 and 4 possible values. This is the abstract consensus layer of Paxos. |
| bosco | `bosco/bosco.tla` | 3 | 2 | N = 1–3, T = F = 0. TypeOK and all four decision lemmas. |
| c1cs | `c1cs/c1cs.tla` | 3 | 2 | Two processes, one to three proposed values, T = F = 0. TypeOK, Validity, Agreement, WeakAgreement and IndStrengthens. |
| LiveHourClock | `SpecifyingSystems/Liveness/{LiveHourClock,HourClock}.tla` | 1 | 1 | AlwaysTick, AllTimes and TypeInvariance on LSpec. |
| StaleShrink | `StaleViewShrink/StaleShrink.tla` | 10 | 3 | Patient rule, 2–3 holders, retention threshold 1–2, view age 1–2 and wait 1–3 with D ≥ L. TypeOK, Safety and the end-of-horizon Progress invariant. |
| MCWriteThroughCache | `SpecifyingSystems/CachingMemory/{MCWriteThroughCache,WriteThroughCacheInstanced,MemoryInterface}.tla` | 9 | 2 | TypeInvariant, Coherence, LM_Inner_TypeInvariant and refinement to LM_Inner_ISpec. |
| MCLiveWriteThroughCache | `SpecifyingSystems/Liveness/{MCLiveWriteThroughCache,LiveWriteThroughCache,WriteThroughCacheInstanced,MemoryInterface}.tla` | 9 | 2 | Same parameter choices, with LM_Inner_LISpec and LM_Inner_Liveness on LSpec. |
| MCLiveInternalMemory | `SpecifyingSystems/Liveness/{MCLiveInternalMemory,LiveInternalMemory,InternalMemory,MemoryInterface}.tla` | 6 | 3 | Both LivenessProperty and Liveness on LISpec. |

The primary bounds are N2 for bosco, N2V2 for c1cs and N2R1L1D1 for StaleShrink. The memory runs use one or two processors (P), addresses (A) and data values (V). The two cache entries vary queue capacity (Q) from one to three. Primary memory runs use one of each. Each configuration lists the actual domains. The small consensus runs exercise message interleavings with no faulty participants. They establish no Byzantine or crash fault tolerance bound.

## T13 additions

These eight entry points add 48 TLA+ runs, including 20 complete graph comparisons. All 16 module copies retain the bytes of the pinned Examples archive. The two primary configurations for AllocatorRefinement and MCFlashWithMutexLive are verbatim. The other 46 runs use local bounds and the checks below. Five original configurations are archived in `original/` under their entries. SingleLaneBridge runs the base module directly, alongside the earlier, separate `MC` wrapper model.

| Entry | Source under `specifications/` | Runs | Graphs | Bounds and checks |
| --- | --- | ---: | ---: | --- |
| aba_asyn_byz | `aba-asyn-byz/aba_asyn_byz.tla` | 2 | 2 | One or two processes (primary N2), T = F = 0. TypeOK, unforgeability, correctness and agreement under weak fairness. These runs cover fault-free executions only. |
| AllocatorImplementation | `allocator/{AllocatorImplementation,SchedulingAllocator}.tla` | 6 | 3 | One to three clients and resources with C × R ≤ 4 (primary C2R1). TypeInvariant, ResourceMutex, Invariant and refinement to SchedAllocator. |
| AllocatorRefinement | `allocator/{AllocatorRefinement,SchedulingAllocator,SimpleAllocator}.tla` | 8 | 2 | One to three clients and resources except C3R3 (primary C3R2). The scheduling allocator must implement SimpleAllocator. |
| Barriers | `barriers/{Barriers,Barrier}.tla` | 5 | 3 | N = 1–5 (primary N2). TypeOK, LockInv, Inv, FlushInv and refinement to BSpec. Uses the upstream translation. |
| MCFlashWithMutexLive | `FlashProtocol/{MCFlashWithMutexLive,FlashWithMutex}.tla` | 6 | 2 | N1 with 1–4 data values and N2 with 1–2 (primary N2D2). All eight progress properties on FairSpec without symmetry reduction. |
| MCVoting | `PaxosHowToWinATuringAward/{MCVoting,Voting,Consensus}.tla` | 9 | 2 | Inv and refinement to C!Spec. Primary A3V2B1. One acceptor with two or three ballots, or two to three acceptors with one ballot. One to three values, with pairwise intersecting majority quorums. |
| MultiPaxos_MC | `MultiPaxos-SMR/{MultiPaxos_MC,MultiPaxos}.tla` | 3 | 3 | One replica with one or two writes, or two replicas with one write. One read and two ballots (primary N1W1B2). TypeOK and Linearizability on the unreduced graph. |
| SingleLaneBridge | `SingleLaneBridge/SingleLaneBridge.tla` | 9 | 3 | (right, left) car counts (1,1), (1,2), (2,2), bridge lengths 1–3 (primary R1L1B2). Invariants, TypeOK and both entry and exit liveness properties. |

The archived original configurations for aba_asyn_byz, AllocatorImplementation, Barriers, MCVoting and MultiPaxos_MC are excluded from discovery. In particular, exploratory MCVoting runs combining multiple acceptors and multiple ballots differed on generated counts. No such run counts as a match.

## T14 additions

The eight new entry points below use 14 byte-for-byte module copies from the pinned archive. All 32 runs compare complete graphs. Four more local configurations exercise the existing SimpleAllocator entry. All 36 compare verdicts, distinct states, generated states and depth. The counts refer to entry modules, so a base module and its model-checking wrapper have separate entries.

| Entry | Source under `specifications/` | Runs | Graphs | Bounds and checks |
| --- | --- | ---: | ---: | --- |
| Elevator | `MultiCarElevator/Elevator.tla` | 4 | 4 | (people, elevators, floors) = (1,2,2), (1,1,2), (1,1,3), (2,1,2). TypeInvariant and SafetyInvariant. |
| FlashWithMutex | `FlashProtocol/FlashWithMutex.tla` | 4 | 4 | Unreduced directory protocol. One node with 1–3 data values or two nodes with one value. TypeOK, cache and memory checks and all five lemmas. |
| FlashWithMutexCMP | `FlashProtocol/{FlashWithMutexCMP,FlashWithMutex}.tla` | 2 | 2 | One concrete node and the abstract Other node, with one or two data values. CMPSpec, ABS_TypeOK, cache and memory checks and all five lemmas. |
| GermanCMPWithMutex | `GermanProtocol/GermanCMPWithMutex.tla` | 2 | 2 | One or two concrete nodes and Other. TypeOK, Coherence and Lemma_1 without folding. |
| GermanData | `GermanProtocol/{GermanData,GermanControl}.tla` | 4 | 4 | One node with 1–3 data values or two nodes with one value. FairSpec with seven invariants, refinement to GermanControl and all three request progress properties. |
| LamportMutex | `lamport_mutex/LamportMutex.tla` | 4 | 4 | Two processes with clock bounds 2–4, or three processes with bound 2. BoundedNetwork and Mutex under ClockConstraint, with no Nat override. |
| MCDisruptor_MPMC | `Disruptor/{MCDisruptor_MPMC,Disruptor_MPMC,RingBuffer}.tla` | 6 | 6 | Two producers. TypeOk and NoDataRaces under StateConstraint. |
| MCDisruptor_SPMC | `Disruptor/{MCDisruptor_SPMC,Disruptor_SPMC,RingBuffer}.tla` | 6 | 6 | One producer. Same safety checks plus Liveliness on the constrained graph. |
| SimpleAllocator (existing) | `allocator/SimpleAllocator.tla` | 4 | 0 | TypeInvariant and ResourceMutex. Six clients and one resource with and without symmetry, plus independent client/resource permutations for 5 × 2 and 4 × 3. |

Both Disruptor models use (readers, buffer size, MaxPublished) = (2,2,3), (1,1,2), (1,2,3), (1,2,4), (2,1,3), (2,3,4). The publication limit bounds the histories, so the SPMC progress result covers those finite graphs only. The FLASH CMP runs check the given abstraction directly and establish no general refinement theorem.

## T15 additions

All 26 additions compare full state valuations, initial states and directed edges. The 22 TLA+ cases include 14 configurations from five new entry modules and eight additional bounded memory and queue configurations. Four further cases check fresh PlusCal translations. Each TLA+ module below matches the pinned archive byte for byte.

| Entry | Upstream path under `specifications/` | Cases | What varies |
| --- | --- | ---: | --- |
| VoucherLifeCycle | `byihive/VoucherLifeCycle.tla` | 2 | Original three-voucher configuration and two vouchers. Check VTypeOK and VConsistent. |
| VoucherIssue | `byihive/VoucherIssue.tla` | 3 | Check VTPTypeOK, VTPConsistent and refinement to VSpec during issuance. |
| VoucherTransfer | `byihive/VoucherTransfer.tla` | 3 | Check consistency across source and destination holders. |
| VoucherRedeem | `byihive/VoucherRedeem.tla` | 3 | Check consistency across holders and collectors. |
| VoucherCancel | `byihive/VoucherCancel.tla` | 3 | Check consistency across holders and issuers on cancellation. |
| MCInnerFIFO | `SpecifyingSystems/FIFO/MCInnerFIFO.tla` | 4 | Two messages with queue bounds 1, 2 and 3, then three messages with bound 1. Check TypeInvariant under qConstraint. |
| MCInnerSequential | `SpecifyingSystems/AdvancedExamples/MCInnerSequential.tla` | 4 | Queue bound 1. Vary process, register, address and value counts as P/R/A/V in filenames. Check DataInvariant and AlwaysResponds on the constrained graphs. |
| 2PCwithBTM | `transaction_commit/2PCwithBTM.tla` | 4 | Two RMs. Independently permit RM failure and primary TM failure. Check TypeOK and Consistency across all four execution paths of the translation oracle. |

Each concrete voucher module imports the original VoucherLifeCycle. The three bounds (vouchers, first role, second role) are (1,2,2), (1,2,1) and (2,1,1). These exercise joint preparation, asymmetric roles and a choice of voucher. Transfer uses source and destination holders. The other protocols use a holder and issuer or collector. All four check VTPTypeOK and VTPConsistent. Only Issue requests refinement, following the original configurations. With primary TM failure disabled in 2PCwithBTM the backup waits for an unreachable `hidden` state. Those two runs disable deadlock checking and make no progress claim.

## T16 additions

These 35 local configurations reuse nine unmodified entry modules from the pinned Examples revision. Every run checks the verdict, generated and distinct states, depth, all state valuations, the initial set and directed edges. The configurations are listed in `T16_GRAPH_CASES` and independently in [the manifest](../../oracle_cases.json).

| Entry under `specifications/` | Runs | Bounds and checks |
| --- | ---: | --- |
| `Paxos/Paxos.tla` | 4 | A1V3B2, A1V4B1, A2V3B1, A3V3B1. TypeOK with an all-acceptor quorum. A, V and B count acceptors, values and ballots. |
| `Paxos/Voting.tla` | 7 | A1V3B2, A1V3B3, A2V1B2, A2V2B2, A2V3B1, A2V3B2, A3V3B1. Inv with an all-acceptor quorum. Two-ballot cases exercise multiple witnesses in ShowsSafeAt. |
| `SimplifiedFastPaxos/FastPaxos.tla` | 4 | One replica with 3 or 4 values, three replicas with 2 or 3 values. Ballots 0 and 1, fast ballot 1. Both quorum families require all replicas. FastTypeOK, FastNontriviality and PaxosConsistency. |
| `transaction_commit/PaxosCommit.tla` | 2 | One RM with 2 or 3 acceptors, all required. Ballots 0 and 1. PCTypeOK. |
| `allocator/SimpleAllocator.tla` | 4 | C2R1, C2R2, C2R3, C3R1. Concrete safety graphs for TypeInvariant and ResourceMutex. |
| `SpecifyingSystems/TLC/MCAlternatingBit.tla` | 6 | One data value with unequal queue bounds (1,2) and (2,1), or three values with all four message/acknowledgement bounds in {1,2}². ABTypeInv under SeqConstraint. |
| `lamport_mutex/LamportMutex.tla` | 2 | Two processes, clock limits 5 and 6. BoundedNetwork and Mutex under ClockConstraint. |
| `Disruptor/MCDisruptor_MPMC.tla` and `Disruptor/MCDisruptor_SPMC.tla` | 6 | Each uses (readers, size, MaxPublished) of (1,1,3), (1,2,2) and (2,2,2). TypeOk and NoDataRaces under StateConstraint. SPMC also checks Liveliness on that finite graph. |

The Paxos family runs above keep deadlock checking disabled, as do both constrained Disruptor models. The matrix and its separate orbit comparison do not increase the oracle count.

## T17 additions

These 40 local configurations use eight unchanged Examples entries. All check temporal properties and compare the full graph, including initial valuations and distinct directed edges. The [manifest](../../oracle_cases.json) and `T17_GRAPH_CASES` independently list them. Each shard takes 20. The four new Chang–Roberts runs also enter the fresh PlusCal suite.

| File under `specifications/` | Runs | Bounds and properties |
| --- | ---: | --- |
| `chang_roberts/MCChangRoberts.tla` | 4 | N = 4, 5. Election liveness with TypeOK and Correctness passes. Termination fails with a stuttering loop at state 5 or 6, respectively. |
| `ReadersWriters/ReadersWriters.tla` | 2 | One and two actors. Recurring entry and exit for both roles under weak fairness. |
| `DiningPhilosophers/DiningPhilosophers.tla` | 4 | 8–11 philosophers. NoLivelock and NoStarvation under per-philosopher strong fairness. |
| `ewd426/TokenRing.tla` | 6 | (N, M) = (3, 2), (3, 4), (4, 3), (4, 4), (5, 4), (5, 5). Stab under weak fairness of Next, without the display alias. |
| `SpanningTree/SpanTree.tla` | 10 | Triangle3, Path4, Star4, Ring4, Complete4, Ring5, Split5, Diamond5, Tree5 and Chord5. Root n1, MaxCardinality = node count + 1. Liveness and Safety include the disconnected case. |
| `allocator/SimpleAllocator.tla` | 8 | LiveC1R2, LiveC1R3, LiveC2R1, LiveC2R2, LiveC2R3, LiveC3R1, LiveC4R1 and LiveC4R2. ClientsWillReturn, ClientsWillObtain and InfOftenSatisfied on concrete graphs. |
| `ewd840/EWD840.tla` | 4 | 1–4 nodes. SpecWFNext with the nested action property AllNodesTerminateIfNoMessages. |
| `GermanProtocol/GermanData.tla` | 2 | Two nodes with two or three data values. FairSpec, all seven invariants, Refinement and three request progress properties. |

## T18 additions

These 20 local configurations cover three new verbatim upstream protocol entries from `efba04f0a2b0bafea3959d7564c0a3d4019b1cea` (10 `.tla` files; four original upstream `.cfg` files preserved verbatim under `original/`). Fourteen concrete configurations compare the complete state graph (state valuations, initial states and distinct directed edges) against Java TLC v1.7.4; five test symmetry reduction (`SYMMETRY`); one reproduces the upstream `SafetyInvariant` counterexample via `.cfg` operator override delegating through `LET CC == INSTANCE CheckpointCoordination`. The [manifest](../../oracle_cases.json) and `T18_GRAPH_CASES` independently list them (10 runs and 7 full graphs per shard).

| Local model | Path under upstream `specifications/` | Runs | Full graphs | Original `.cfg` (archived in `original/`) | Bounded configurations and checks |
| --- | --- | ---: | ---: | --- | --- |
| `MCCheckpointCoordination` | `CheckpointCoordination/{MCCheckpointCoordination,CheckpointCoordination}.tla` | 8 | 4 | `MCCheckpointCoordination.cfg`, `MCCheckpointCoordinationFailure.cfg` | 2 nodes, Majority=2. `N2L1`, `N2L1Override`, `N2L2`, `N2L2Override` concrete safety graphs; `N2L1Sym`, `N2L2Sym`, `N2L2OverrideSym` with `NodeSymmetry`; `N2L3Failure` (MaxLog=3) reproducing the `SafetyInvariant` violation (13-state counterexample). Override configs use `ShouldReplaceLease <- IncorrectlyOptimizedShouldReplaceLease` (exercising `LET CC == INSTANCE CheckpointCoordination`). |
| `MCKVsnap` | `KeyValueStore/{MCKVsnap,KVsnap,ClientCentric,Util}.tla` + `LICENSE` | 6 | 4 | `MCKVsnap.cfg` | `K1T2`, `K1T3`, `K2T1` and `K2T2` concrete models checking `TypeOK`, `SnapshotIsolation`, `Termination` (and `Serialization` on single-key or single-tx models), exercising `ReduceSet(\intersect, ...)` in `Util.tla` and `INSTANCE ClientCentric`. `K1T3Sym` and `K2T2Sym` check safety under `TxIdSymmetric`. (`ClientCentric.tla` is under BSD 2-Clause, preserved in `MCKVsnap/LICENSE`.) |
| `MC_HDiskSynod` | `diskpaxos/{MC_HDiskSynod,HDiskSynod,DiskSynod,Synod}.tla` | 6 | 6 | `MC_HDiskSynod.cfg` | `N1D1I1B1`, `N1D1I1B2`, `N1D1I1B3`, `N1D1I2B1`, `N1D1I2B2` and `N2D2I1B1` concrete safety models checking `HInv1..HInv4` and `HInv6`, exercising nested `MODULE Inner`, parameterized `IS(chosen, allInput) == INSTANCE Inner`, and `\EE` parsing in `Synod.tla`. |

## T20 additions

15 modules and two configurations (LockHS and kvstore) are copied from the exact archive paths below. Eight local configurations leave all module bytes intact. Header audit covers the first 8 KiB of every file. No independent license files occur in these five archive directories. EnvironmentController.tla refers to a bundled LICENSE. See [NOTICE](../../../NOTICE) for credits and the Examples MIT text.

| Entry | Archive directory and modules | Scope |
| --- | --- | --- |
| APspanning | spanning/{APspanning,spanning} | Three-node path, then an isolated fourth node. Weak fairness, Termination and OneParent. |
| EnvironmentController | detector_chan96/{EnvironmentController,Age_Channel,EPFailureDetector} | Two clocks without crashes, one process with a possible crash, and the PHI=0 deadlock control. No claim about two live peers after a crash. |
| TLCSailfish1 | dag-consensus/{TLCSailfish1,Sailfish,BlockDag,Digraph,Utils} | Three rounds with one Byzantine node, agreement and a separate Falsy1 reachability probe. The bounded Liveness invariant cannot exercise rounds beyond GST+1 here. |
| LockHS | locks_auxiliary_vars/{LockHS,Lock,Peterson,Stuttering} | Original configuration. Auxiliary history and stuttering variables refine Lock and Peterson. NaturalsInduction is only used in proofs. |
| kvstore | btree/kvstore | Original three-key abstract request/response model. Does not check the concrete B-tree. |

## Fresh PlusCal translations

`demo/verify_tlc.py` removes the vendored translation from the algorithm module before compiling with Java `pcal.trans` and MoonBit. It compares both translations with the vendored Java baseline and runs the MoonBit translation through the native checker. The PlusCal suite runs 61 configurations across eleven source algorithms.

| PlusCal source | Path under upstream `specifications/` | Configurations |
| --- | --- | --- |
| `ChangRoberts` | `chang_roberts/{ChangRoberts,MCChangRoberts}.tla` | Three, four and five nodes. Each size checks election liveness and the expected `Termination` violation separately. |
| `DijkstraMutex` | `dijkstra-mutex/DijkstraMutex.tla` | The existing two-process mutual exclusion case. |
| `DiningPhilosophersPCal` | `DiningPhilosophers/DiningPhilosophersPCal.tla` | The original five-philosopher configuration and the existing 2, 3, 4, 6 and 7 variants. |
| `QueensPluscal` | `N-Queens/QueensPluscal.tla` | Local 4-queens safety and termination checks using upstream `LiveSpec`, plus `NoSolutions` and unfair-termination counterexamples. |
| `Echo` | `echo/{Echo,MCEcho,Relation}.tla` | The original complete graph and local `R2` connected-graph model, with the original invariants. |
| `EWD687aPlusCal` | `ewd687a/EWD687aPlusCal.tla` | Two nodes and queue bounds one through four, with the original state constraint, invariants and liveness property. |
| `2PCwithBTM` | `transaction_commit/2PCwithBTM.{tla,cfg}` | Original three-resource-manager failure model and all four two-RM failure policies listed above. |
| `Slush` | `SlushProtocol/Slush.tla` | Two nodes, one through four iterations, sample size and flip threshold of one, with the upstream type invariant. |
| `BinarySearch` | `LoopInvariance/{BinarySearch,MCBinarySearch}.tla` | Sixteen finite sequence configurations with the original correctness and termination checks. |
| `Reachable` | `MisraReachability/{MCReachable,Reachable,Reachability}.tla` | Two bounded instances of Misra’s sequential reachability algorithm. |
| `ParReach` | `MisraReachability/{MCParReach,ParReach,Reachable,Reachability}.tla` | Six Termination and six Refines runs with one to three workers. |
