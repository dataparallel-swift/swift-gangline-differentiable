# Gangline + Differentiation

An experimental Swift project exploring forward- and reverse-mode differentiation
of Gangline programs. The current implementation provides a typed network IR,
binding and storage normalisation, and Swift primal emission. The capture probes
are separate experiments. Automatic differentiation remains future work.

## Examples

- The [shared nonlinear producer](docs/SHARED-PRODUCER-SPLIT.md) computes one
  nonlinear value per input and uses the resulting buffer in two reductions. Its
  handwritten forward and reverse show how shared values, saved primal
  information and accumulated cotangents fit together.
- [Write thrice](docs/WRITE-THRICE-FIXTURE.md) overwrites a buffer, adds routed
  contributions with repeated destinations, then adds a dense input. It has
  handwritten derivative controls and examples of emitted primal code.
- The [primal-emission corpus](docs/PRIMAL-EMISSION.md) also checks conditional
  overwrite, live reads, partial writes and other effects against independent
  controls. The [storage guide](docs/STORAGE-CONTRACTS.md) explains the synthetic
  IR examples for partial writes and component-level access.

## Development

SwiftPM resolves Gangline 0.1.0 by default. Set GANGLINE_PATH to use a
compatible local checkout. Linux on Noble is the primary validation environment.

    scripts/build-linux.sh
    scripts/test-linux.sh
    scripts/check-ir-grammar.sh
    scripts/check-primal-emission.sh
    python3 scripts/check-research-docs.py

See the [development guide](docs/DEVELOPMENT.md) for toolchain and macOS setup,
the [architecture](docs/ARCHITECTURE.md) for the repository layout, and the
[benchmark guide](docs/BENCHMARK-REFERENCE.md) for optional comparisons.
