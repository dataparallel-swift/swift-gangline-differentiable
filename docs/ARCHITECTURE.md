# Repository architecture

This repository currently contains research documentation, handwritten numerical
references and benchmark probes. There is no automatic differentiation library,
code generator or public API yet; no `Sources/` directory is needed.

## Executable research

`Benchmarks/Reference` contains ordinary upstream Gangline programs and matched
explicit-loop controls. `UpstreamSplitReference` is an internal fixture module
so both tests and measurement drivers can compile those functions. It is not a
library product or a user-facing differentiation API.

`Benchmarks/SharedNonlinear` times the complete reference through that module.
`Benchmarks/ReductionProbe` and `Benchmarks/SpecializationProbe` isolate execution
and compiler-visibility effects. `Benchmarks/SwiftADControls` and its separate
runner are optional controls. The [benchmark guide](BENCHMARK-REFERENCE.md) owns
commands, methodology, current findings and archival policy.

`Benchmarks/Support` is temporary measurement plumbing. Extraction of the
Criterion-inspired harness is a separate workstream; integrate its reusable
package when ready rather than expanding this support into another framework.

## Dependencies and storage

The reference imports Foundation, Gangline and GanglineSequential. Rank-one Double
execution needs no Multiarray. Linux runs use a read-only local upstream mount;
[development instructions](DEVELOPMENT.md) own setup and overrides. Optional Swift
AD controls add the local swift-differentiation package only when requested.

Residuals are explicit owned values. Pointer-backed endpoints live only within
synchronous buffer borrows. Their local source comments own aliasing and lifetime
reasoning; the [worked split](SHARED-PRODUCER-SPLIT.md) owns the mathematics.

Keep raw benchmark output and generated IR in ignored artifact directories.
Documentation records compact methods, conclusions, provenance and known limits.
The backup branch named in the benchmark guide preserves the removed runtime
experiment and its raw evidence; main does not maintain that execution path.
