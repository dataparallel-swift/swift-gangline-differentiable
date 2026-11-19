# Repository architecture

## Core IR

`Sources/GanglineIR` owns the [network AST](CORE-IR.md), SwiftSyntax wrappers,
structural validator and inspection printers. Pretty/Text.swift retains the text
format; Pretty/Mermaid.swift projects the source network to a Mermaid flowchart.
[Diagram instructions](IR-DIAGRAMS.md) own the fixture export/render workflow;
renderers and terminal display stay outside the core. Lazy endpoint/combinator expressions
are separate from executing statements. Pull, Push and value expressions have
separate types, with generic typed bindings/references and shared let/var
initializers; polarity is enforced when constructing the AST. Structured
conditionals retain both statement regions; their source scopes are validated,
and normalization supplies structured SSA results. The primal emitter lowers both
branches; source capture remains later work. Lazy segmented
reduction is an explicit Pull node; ordered read-only checks retain validation
inside conditional regions. Storage contracts describe logical resources and views
without choosing physical containers or allocation layout.

The earlier uncommitted macro, host generator, build plugin, full AST fixtures
and effect graph were removed during core redesign. There is no current
`Examples/` or root plugin target. The committed isolated probes remain staging
evidence; a source frontend will be built against this core later.
`SSA/` owns [normalization](SSA.md), explicit region results, terminal footprints
and dependency derivation. The text printer also inspects normalized programs;
Mermaid projects source and normalized programs.
`Emit/Swift.swift` owns [primal emission](PRIMAL-EMISSION.md) from normalized IR
to ordinary upstream Gangline functions. It preserves the supplied declaration
context and uses SwiftSyntax reference rewriting; generated kernels have no IR
runtime dependency.
`Tests/GanglineIRTests` constructs small networks and handwritten milestone/
production-shaped programs. The [storage note](STORAGE-CONTRACTS.md) owns the
borrowed-kernel boundary and accepted invariant set. Core metadata records these
contracts; normalization consumes supplied facts conservatively. Runtime
establishment and AD interpretation remain later work. Tests establish structure,
not a proof of those runtime contracts.

The core uses public SwiftSyntax through a thin wrapper; SwiftParser is a test
dependency. The manifest allows compatible 602.x versions and Package.resolved
records the tested version. A range does not guarantee availability of matching
prebuilt binaries for a particular compiler/platform.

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
