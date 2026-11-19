# Gangline + Differentiation

Generate forward- and/or reverse-mode derivatives of Gangline programs.

## Scope

Explore forward- and reverse-mode differentiation of Gangline programs.

## Research and development

The complete handwritten [upstream Gangline reference](Benchmarks/Reference/GanglineProgram.swift)
contains the ordinary primal, augmented forward, explicit residual record and
seeded reverse for the shared nonlinear producer. It imports only upstream
Gangline and Foundation. [Reference measurements and controls](docs/BENCHMARK-REFERENCE.md)
explain the target and its current execution costs.

Automatic differentiation is **not implemented**. Primal Swift emission from
handwritten normalized IR is implemented.
A second [write-thrice reference](docs/WRITE-THRICE-FIXTURE.md) exercises repeated
writes and accumulation into one buffer, with a handwritten floating-point split
and independent correctness controls. Both examples are targets for automatic
transformation, not automatically differentiated programs yet.

The [automatic-generation working design](docs/AUTOMATIC-GENERATION-DESIGN.md)
records the generation design, the decisions of November 7 and the questions
still open.

Run the standalone [reconstruction probe](scripts/ad-reconstruction-probe.swift)
with `scripts/run-linux.sh swift scripts/ad-reconstruction-probe.swift`, or
`swift scripts/ad-reconstruction-probe.swift` on macOS. It checks small concrete
array and scalar tape mechanisms, not the historical benchmark claims.

Check portable Markdown links and diagrams with
`python3 scripts/check-research-docs.py`. This checks local targets, including
heading anchors, and rejects links to excluded evidence or outside the repository.

## Development setup

See [development instructions](docs/DEVELOPMENT.md) for the audited dependency,
Linux/native commands and tool prerequisites. The runner mounts a local Gangline
checkout read-only in the Noble container; `GANGLINE_PATH` overrides the default
sibling location. Multiarray is not required for this first rank-one milestone.

```sh
scripts/build-linux.sh
scripts/test-linux.sh
```

Run the reference and optional Swift AD comparisons with:

```sh
scripts/benchmark-upstream-reference.sh --swift-ad
scripts/test-swift-ad-controls.sh
```

The optional controls need the pinned local `swift-differentiation` checkout;
see [reference instructions](docs/BENCHMARK-REFERENCE.md).
The [worked split](docs/SHARED-PRODUCER-SPLIT.md) explains the target mathematics;
[repository architecture](docs/ARCHITECTURE.md) explains the current layout.
