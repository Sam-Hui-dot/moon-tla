# Third-Party Notices and Licenses (Sam-Hui-dot/moon-tla)

`Sam-Hui-dot/moon-tla` itself is licensed under the **Apache License, Version 2.0** (see [`LICENSE`](LICENSE)).

## 1. `moonbitlang/core` & Embedded Standard Library Components

- **Scope**: compiled browser studio JavaScript bundle (`docs/moon-tla.js`)
- **Upstream**: https://github.com/moonbitlang/core
- **License**: Apache-2.0 (see [`LICENSE`](LICENSE) and [`docs/LICENSE`](docs/LICENSE)) plus embedded BSD-3-Clause (Golang, V8, FreeBSD), MIT (musl / Arm Limited / Rich Felker), Sun fdlibm, and Zlib (Orson Peters) components.
- **Verbatim Attribution**: See [`NOTICE`](NOTICE) (also mirrored alongside compiled artifacts).

## 2. `tlaplus/Examples` (Adapted TLA+ Specifications in `demo/specs/`)

- **Scope**: Adapted classic protocol specifications in `demo/specs/` (`TCommit.tla`, `TwoPhase.tla`, `TwoPhaseBuggy.tla`, `TwoPhaseSym.tla`, `TwoPhaseRefinement.tla`, `DieHard.tla`, `EWD840.tla`, `PaxosConsensus.tla`, `PaxosSym.tla`, `Bakery.tla`, `BakeryScale.tla`, `ChandyLamport.tla`) and the compiled browser presets in `docs/samples.js`.
- **Upstream**: https://github.com/tlaplus/Examples
- **License**: MIT License (see [`demo/specs/LICENSE`](demo/specs/LICENSE) and [`NOTICE`](NOTICE)).
- **Additional upstream sources**: [`demo/specs/upstream/`](demo/specs/upstream/README.md) contains verbatim MIT-licensed modules and their original source headers. Its provenance table records the upstream revision, file paths, and configuration variants.
