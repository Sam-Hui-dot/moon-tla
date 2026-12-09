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
- **Verbatim sources** in [`demo/specs/upstream/`](demo/specs/upstream/README.md) are pinned to [`efba04f0a2b0bafea3959d7564c0a3d4019b1cea`](https://github.com/tlaplus/Examples/tree/efba04f0a2b0bafea3959d7564c0a3d4019b1cea). The upstream [MIT license](https://github.com/tlaplus/Examples/blob/efba04f0a2b0bafea3959d7564c0a3d4019b1cea/LICENSE.md) applies to all 57 vendored modules, including PlusCal source modules and dependencies. The two browser PlusCal presets embed `QueensPluscal.tla` with its pregenerated translation removed. The provenance table lists the original paths and TLC configurations.
