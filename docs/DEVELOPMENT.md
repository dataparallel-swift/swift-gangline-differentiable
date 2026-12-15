# Development dependencies and validation

## Get started

The default dependency is Gangline 0.1.0. SwiftPM resolves it and SwiftSyntax
from public repositories using Package.resolved. For local Gangline
development, point GANGLINE_PATH at a compatible checkout.

    GANGLINE_PATH=/path/to/swift-gangline scripts/test-linux.sh

Use Swift 6.3.3 on Ubuntu Noble for the same environment as CI. On macOS,
start Podman to run the Linux scripts. When GANGLINE_PATH is set, the runner
mounts that checkout read-only. Relative overrides resolve from this
repository when using the scripts. You can also run the package tests with
Swift directly on macOS 26 or later.

    swift test -c release

## Validation

    scripts/test-linux.sh
    scripts/check-ir-grammar.sh
    scripts/check-primal-emission.sh
    python3 scripts/check-research-docs.py

Install the pinned SwiftFormat and SwiftLint tools for preflight. Preflight
also needs Git and ripgrep.

    scripts/install-swiftformat.sh
    scripts/install-swiftlint.sh
    scripts/preflight.sh

## Core IR

`swift build` compiles the core library and numerical references. It does not run
a reification tool or print a network. The [core note](CORE-IR.md) owns the grammar
and inspection API. Run `scripts/test-linux.sh --filter GanglineIRTests` for the
core tests or `scripts/test-linux.sh` for the full authoritative suite.

Run `scripts/check-ir-grammar.sh` for compiler acceptance/rejection checks. It
builds the GanglineIR target, then type-checks one valid fixture and the negative
fixtures under Tests/GanglineIRTypecheckFixtures. Each invalid fixture must fail
with its expected diagnostic, so an import/toolchain failure cannot silently
count as successful grammar rejection. These checks run separately from the
runtime test suite.

The manifest uses public SwiftSyntax with a 602.x compatibility range;
Package.resolved records the tested version. SwiftParser is needed by tests.
The root has no macro/SPI linkage or dependency on the current source frontend.

For compiled primal-emission checks, run `scripts/check-primal-emission.sh`.
The [emission guide](PRIMAL-EMISSION.md) owns the lowering boundary, deterministic
corpus and inspectable artifact paths. This command builds generated ordinary
Gangline code in a separate package, independently of the root IR test executable.

For source-network diagrams, use `program.mermaidDiagram` or run
`scripts/export-ir-diagrams.sh` to export the handwritten fixtures. The
[diagram guide](IR-DIAGRAMS.md) owns rendering and Ghostty/Kitty display commands.

## Benchmark and optional control commands

The [benchmark guide](BENCHMARK-REFERENCE.md) owns reproduction commands,
measurement boundaries, source layout and artifact locations. Linux scripts build
release products before sampling. Do not collect timings concurrently with builds.

For optional Swift AD controls, supply `../../swift-differentiation` or
`SWIFT_DIFFERENTIATION_PATH`. The wrapper sets the manifest flag and mounts the
extra dependency read-only on macOS:

```sh
scripts/test-swift-ad-controls.sh
scripts/benchmark-upstream-reference.sh --swift-ad
```
