# Capturing ordinary Gangline combinator syntax

**Audience:** Contributors choosing the differentiation frontend.
**Status:** Bounded experiment completed November 6, 2026. Primal capture and
generation only; no differentiation or production API.

The [probe](../Probes/APICompatibility/Package.swift) compares source preprocessing
with a function macro. Both accept the same combinator body as upstream Gangline,
including ordinary scalar closures. Neither needs mangled closure names or
handwritten `UnaryFunction` descriptors. The macro route is the preferred next
frontend experiment because it also works while SwiftPM builds the host generator.

## What the user writes

The three complete files are kept together for direct comparison:

- [Kernel.swift.txt](../Probes/APICompatibility/Fixture/Kernel.swift.txt): ordinary
  upstream Gangline input.
- [ReifiedKernel.swift.txt](../Probes/APICompatibility/Fixture/ReifiedKernel.swift.txt):
  differentiation input, with `@Reify` written explicitly.
- [ExpectedGenerated.swift.txt](../Probes/APICompatibility/Fixture/ExpectedGenerated.swift.txt):
  numerical output snapshot, checked against actual generation by the probe.

These `.swift.txt` fixtures are copied into their respective SwiftPM targets by
the driver. The two inputs differ only in the Gangline import and annotation;
the script checks that relationship and uses the annotated file directly. The
output snapshot is emitted numerical code, not the macro's intermediate peer.

The complete [kernel](../Probes/APICompatibility/Fixture/Kernel.swift.txt) imports
Gangline, GanglineSequential and a shared scalar support module. Its body includes:

```swift
let source = Pull(shape: shape, from: input)
let shared = source.map(twice).map { $0 * scale }
let sink = Push<1, Never, Double>(shape: shape, into: scratch)
sink.drain(from: shared, using: .sequential())
let reread = Pull(shape: shape, from: UnsafeBufferPointer(scratch))
let routed = gather(reread, shape: shape) { i in [route[i[0]]] }
```

It also maps `Double` to `Int`, contramaps the sink back to `Double`, then scatters
another use of the shared producer into scratch. There are three ordered drains.
`scale` and `route` are runtime kernel parameters, not generator-time constants.

For the macro route, change the import to `GanglineDifferentiation` and annotate
the kernel with `@Reify`. The body is unchanged. No per-combinator macro spelling
is needed. The peer macro preserves the original function and creates a separate
`capturedkernel` function with instrumented calls. Its intentionally provisional
name and global metadata declarations support one annotated kernel per module.

Import-only source type checks and can record the structural operations inside a
registered capture session, but lacks scalar syntax metadata. Emission rejects
that case explicitly. This is kernel-body compatibility, not transparent execution
of an arbitrary application after changing its import. The host driver still
registers buffers, establishes a capture session and selects the captured entry.

## How closures survive staging

The shared [syntax instrumenter](../Probes/APICompatibility/Sources/SyntaxSupport/Instrument.swift)
changes a capture-side call internally into:

```swift
source.map({ $0 * scale }, captureSource: "{ $0 * scale }")
```

Swift checks the actual closure against the generic, `@Sendable`, typed-throwing
signature. The capture layer records its syntax without executing or retaining
the numerical closure. Generated code inserts that closure into a function with
the original parameter names and types. Therefore `scale` binds to the numerical
caller's runtime argument. It is never serialized from the host process.

Named scalar functions use their ordinary source spelling. Here `twice` lives in
a shared `ScalarSupport` module, available to both host and numerical builds.
Arbitrary private helpers in the declaration module are not automatically made
available to generated code. Kernel-level scalar bindings, closure variables, nested
functions and mutable captures need a separate scope/environment policy.

The same mechanism preserves the runtime gather/scatter routing closures. Capture
uses an empty route array and NaN scalar parameters without evaluating them.
Bounds and collision obligations remain those of the generated upstream program;
the generator cannot validate the contents of an unknown runtime route.

Reproducing a scalar function is separate from differentiating it. This probe
does not prove purity, synthesize scalar derivatives, classify captured parameters
as active/passive or implement Swift AD interoperability. In particular, the
`Int` conversion tests type compatibility, not differentiability.

## Source preprocessing versus macros

| Approach | Source change | Build behavior | Tradeoff |
| --- | --- | --- | --- |
| SwiftSyntax preprocessing | Import selection can be automatic; original kernel body unchanged | Explicit preparation before building the host declaration works | Separate preparation/invalidation step unless another integration mechanism is established |
| Function peer macro plus build plugin | Import change and one `@Reify` annotation | Clean ordinary SwiftPM build compiles the macro, host declaration and generator, then generates numerical Swift | Small explicit annotation; bounded syntactic rewriting and diagnostics need qualification |
| Default-argument expression macro | Could attach a call-site ID without changing call syntax | The tested macro compiled but received `node=#CallSite; lexical=[]` | Does not receive the sibling scalar closure or expose its resolved compiler symbol |

An attempted nested build-plugin arrangement generated the host declaration via
one plugin, then used it as a dependency of another plugin's generator tool.
On Swift 6.3.3, tool bootstrap compiled the declaration without the generated
source and failed with missing kernel/metadata declarations. The outer destination
build later attempted preparation, too late for that bootstrap. This rules out
that tested arrangement, not every possible SwiftPM preprocessing integration.
The macro route avoids this prerequisite build-command dependency.

The macro and standalone preprocessor share the same rewriting implementation.
The final graph is still an explicit host-side representation; generated numerical
code imports only Gangline, GanglineSequential and ScalarSupport. There is no
numerical graph dispatcher or runtime scalar-name lookup.

## Endpoint and effect boundary

The capture module shadows generic `Pull<Rank, Failure, Element>` and
`Push<Rank, Failure, Element>`, reusing upstream GanglineCore shape/index/backend
types. Tested combinators preserve generic element changes, typed throws,
`@Sendable` closure arguments and terminal spelling. Compile-only fixtures also
check cross-rank gather/scatter with a concrete typed error. Explicit typed-throws
annotations were needed on those routing closures in both upstream and capture
builds; inferred `Never` initially failed conversion to the concrete error.

Only buffer-backed endpoint constructors are supported. The host registers three
disjoint whole buffers with explicit parameter names. Their addresses bind the
temporary host arguments to symbolic ports; those addresses never enter emitted
code. Views, empty buffers and alias discovery are not qualified here. Earlier
[network capture work](NETWORK-CAPTURE.md) owns the more detailed view experiment.

Both syntax entry points reject raw producer/consumer initializer bodies and
direct references to known raw endpoint parameters inside scalar/routing closures.
This is a conservative syntax check, not an effect system: indirect reads through
helpers/globals are not discovered, and shadowed names can cause false positives.
Scalar providers must honor a purity/effect contract before graph transformations
can be trusted. A future raw endpoint escape hatch needs explicit effects and
local derivative behavior; it does not follow from accepting a Swift closure.

The emitter records whole-buffer versions and RAW/WAR/WAW ordering. For this
fixture, the second drain reads `scratch@1`; the third overwrites it and follows
the first two. It preserves drain order and does no scheduling or AD. Expression
identity is still not immutable logical value identity across writes.

## Reproduction and evidence

Run from the repository root:

```sh
scripts/probe-api-compatibility.sh
```

- Clean source-prepared and clean macro builds pass. Their emitted numerical
  Swift is byte-identical.
- Each path agrees with the separately compiled, unchanged upstream kernel and
  an independent control over 32 invocations: two inputs, four runtime scales,
  repeated/identity gather routes and repeated calls on reused output buffers.
- Editing the annotated declaration's closure to use `scale + 1` triggers macro
  expansion, host rebuilding and generation through ordinary SwiftPM. Another
  32 invocations agree with independently adjusted controls.
- Import-only capture fails emission with a missing-scalar-syntax diagnostic.
- Raw endpoints, direct hidden endpoint reads and local scalar bindings fail
  through both preprocessing and the macro. Repair rebuilds and passes again.
- Compile-only rank/element/typed-error signature fixtures pass under both imports.
- The final numerical executable contains no symbols from the capture,
  declaration, macro or syntax-support modules.

This spike uses the toolchain's SwiftSyntax libraries and an SPI message transport
to avoid downloading a macro package. Those paths/APIs are experimental; a shipped
library should use a pinned supported swift-syntax/SwiftCompilerPlugin setup.
The command is Linux-focused; native macOS packaging is not qualified. No numerical
performance, compiler optimization or compile-time cost claim is made.

## Recommendation
