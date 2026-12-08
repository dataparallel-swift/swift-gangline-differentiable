# Development dependencies and validation

This research checkout builds the core network IR, executable references and tests.
## Local dependency setup

`Package.swift` uses `GANGLINE_PATH`, defaulting to `../swift-gangline`. The source
must provide `reduceTree`, `reduceChunks`, Gangline and GanglineSequential.
The Gangline 0.1.0 tag uses a different reduction API.
Check revision and dirty state before comparing results:

```sh
git -C ../swift-gangline rev-parse HEAD
git -C ../swift-gangline status --short
GANGLINE_PATH=/path/to/swift-gangline scripts/test-linux.sh
```

## Linux and macOS

Linux in `docker.io/library/swift:6.3.3-noble` is authoritative. On macOS, start
Podman if needed. The runner mounts this repository writable at `/workspace` and
Gangline read-only at `/dependencies/swift-gangline`, translating the override
accordingly. Relative host overrides resolve from this repository. Native Linux
runs commands directly rather than installing a container compiler.

```sh
scripts/run-linux.sh swift --version
scripts/build-linux.sh
scripts/test-linux.sh
scripts/preflight.sh
python3 scripts/check-research-docs.py
```

Native macOS validation is also supported:

```sh
swift test -c release --scratch-path .build/macos/release
```

Record the native compiler version; native success does not replace Linux checks.
SwiftFormat/SwiftLint versions must match their repository pin files. Preflight
also needs Bash, Git and ripgrep. There is no DocC build while no public API exists.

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
