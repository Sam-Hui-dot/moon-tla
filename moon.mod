name = "Sam-Hui-dot/moon-tla"

version = "0.10.1"

license = "Apache-2.0"

readme = "README.md"

repository = "https://github.com/Sam-Hui-dot/moon-tla"

keywords = [
  "tla",
  "tlaplus",
  "pluscal",
  "compiler",
  "action-coverage",
  "source-maps",
  "model-checker",
  "action-ltl",
  "gba",
  "liveness",
  "itf",
  "svg",
  "browser",
  "zero-upload",
]

description = "Pure-MoonBit PlusCal compiler with source-mapped Action Coverage and TLA+ model checker with general Action-LTL liveness checking via generalized Büchi automata (GBA), ITF trace replay, SVG counterexample visualization, and a zero-upload browser studio"

preferred_target = "wasm"

import {
  "moonbitlang/async@0.22.4",
}
