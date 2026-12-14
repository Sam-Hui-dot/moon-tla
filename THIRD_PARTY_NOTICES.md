# Third-Party Notices and Licenses (Sam-Hui-dot/moon-tla)

`Sam-Hui-dot/moon-tla` itself is licensed under the **Apache License, Version 2.0** (see [`LICENSE`](LICENSE)).

## 1. `moonbitlang/core` & Embedded Standard Library Components

- **Scope**: compiled browser studio JavaScript bundle (`docs/moon-tla.js`)
- **Upstream**: https://github.com/moonbitlang/core
- **License**: Apache-2.0 (see [`LICENSE`](LICENSE) and [`docs/LICENSE`](docs/LICENSE)) plus embedded BSD-3-Clause (Golang, V8, FreeBSD), MIT (musl / Arm Limited / Rich Felker), Sun fdlibm, and Zlib (Orson Peters) components.
- **Verbatim Attribution**: See [`NOTICE`](NOTICE) (also mirrored alongside compiled artifacts).

## 2. `tlaplus/Examples` specifications

- **Scope**: Adapted classic protocol specifications in `demo/specs/` (`TCommit.tla`, `TwoPhase.tla`, `TwoPhaseBuggy.tla`, `TwoPhaseSym.tla`, `TwoPhaseRefinement.tla`, `DieHard.tla`, `EWD840.tla`, `PaxosConsensus.tla`, `PaxosSym.tla`, `Bakery.tla`, `BakeryScale.tla`, `ChandyLamport.tla`) and the compiled browser presets in `docs/samples.js`.
- **Upstream**: https://github.com/tlaplus/Examples
- **License**: MIT License (see [`demo/specs/LICENSE`](demo/specs/LICENSE) and [`NOTICE`](NOTICE)).
- **Verbatim sources** in [`demo/specs/upstream/`](demo/specs/upstream/README.md) are pinned to [`efba04f0a2b0bafea3959d7564c0a3d4019b1cea`](https://github.com/tlaplus/Examples/tree/efba04f0a2b0bafea3959d7564c0a3d4019b1cea). The upstream [MIT license](https://github.com/tlaplus/Examples/blob/efba04f0a2b0bafea3959d7564c0a3d4019b1cea/LICENSE.md) applies to all 168 vendored Examples .tla files and 62 verbatim Examples .cfg files, including PlusCal source modules and dependencies. The two browser PlusCal presets embed `QueensPluscal.tla` with its pregenerated translation removed. The [provenance table](demo/specs/upstream/README.md#t13-additions) covers the new asynchronous agreement, allocator, barrier, FLASH liveness, voting, Multi-Paxos and single-lane bridge models. The remaining 362 of 424 configuration files are local model configurations.

## 3. Conformance library sources

The upstream conformance tree contains 182 TLA+ files, including 168 Examples sources and 14 library file copies. Nine of the library copies and both license files are in `_libraries`, for a total of 11 files there. The five adjacent CommunityModules copies are EWD998/{Folds,Functions}.tla and EWD998PCal/{BagsExt,Folds,Functions}.tla.

- The `Functions`, `Folds`, `BagsExt`, `SequencesExt` and `FiniteSetsExt` modules come from [tlaplus/CommunityModules at debd73d](https://github.com/tlaplus/CommunityModules/tree/debd73dfc00836b85ce6691ca6a1273c4308f68c/modules). The [MIT license](demo/specs/upstream/_libraries/LICENSE-CommunityModules) and original source headers are preserved.
- The `TLAPS`, `FiniteSetTheorems`, `WellFoundedInduction` and `NaturalsInduction` modules used by Java TLC come from [tlaplus/tlapm at a24a388](https://github.com/tlaplus/tlapm/tree/a24a3881daff16863f73c81caffcbaf097446ea4/library). The [redistribution terms](demo/specs/upstream/_libraries/LICENSE-tlapm) and original source headers are preserved.
