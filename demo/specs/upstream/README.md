# Upstream TLA+ Examples

The 12 `.tla` files in this directory are byte-for-byte copies from [tlaplus/Examples at `efba04f0a2b0bafea3959d7564c0a3d4019b1cea`](https://github.com/tlaplus/Examples/tree/efba04f0a2b0bafea3959d7564c0a3d4019b1cea/specifications). The upstream MIT terms and copyright notice are in [../LICENSE](../LICENSE). The source files retain their original authorship comments and headers.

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

The verifier runs both checkers on each identical `.tla` and `.cfg` pair. Model directories keep modules with existing demo names distinct and keep the Chang–Roberts instance dependency next to its caller.
