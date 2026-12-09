# Upstream TLA+ Examples

The 41 `.tla` files in this directory are byte-for-byte copies from [tlaplus/Examples at `efba04f0a2b0bafea3959d7564c0a3d4019b1cea`](https://github.com/tlaplus/Examples/tree/efba04f0a2b0bafea3959d7564c0a3d4019b1cea/specifications). The upstream [LICENSE.md](https://github.com/tlaplus/Examples/blob/efba04f0a2b0bafea3959d7564c0a3d4019b1cea/LICENSE.md) applies to these files. The MIT text and copyright notice are reproduced in [../LICENSE](../LICENSE). The source files retain their original authorship comments and headers.

| Local model | Path under upstream `specifications/` | Configuration |
| --- | --- | --- |
| `MCChangRoberts` | `chang_roberts/{MCChangRoberts,ChangRoberts}.tla` | Original. Local `Termination.cfg` also checks the original termination formula and is expected to produce a lasso. |
| `DijkstraMutex` | `dijkstra-mutex/DijkstraMutex.tla` | Local two-process safety model with the original mutual-exclusion invariant. |
| `TokenRing` | `ewd426/TokenRing.tla` | Local 3-node, 3-value model for the original type and stabilization checks. The TLC trace `ALIAS` directive is omitted from this configuration. |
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

The verifier runs both checkers on 99 configurations across 29 upstream models. The model directories separate identically named demo modules and keep each source dependency alongside its caller. The `.tla` files retain their upstream bytes. Local `.cfg` variants select operators and bound inputs.
