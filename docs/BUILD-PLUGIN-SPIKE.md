# SwiftPM integration of build-time network capture

**Audience:** Contributors deciding how to integrate structural generation into
ordinary Swift builds.
**Status:** Bounded integration experiment completed November 5, 2026. Host-side
Swift capture, analysis and source emission work through a SwiftPM build-tool
plugin. No automatic differentiation or production API is implemented.

The [frontend comparison](SWIFT-FRONTEND-SPIKE.md) owns the prior alternatives;
this note owns build integration and its evidence. The
[working design](AUTOMATIC-GENERATION-DESIGN.md) owns the broader pipeline.

## Package and dependency boundary

The isolated [probe package](../Probes/BuildPlugin/Package.swift) has six targets,
all in one package:

| Target | Role and dependencies |
| --- | --- |
| `KernelSupport` | Shared `Real` alias and named scalar functions |
| `GanglineDifferentiation` | Experimental symbolic sources/sinks, capture, dependency analysis and Swift emission; host-side code without a Gangline dependency |
| `ProgramDeclaration` | Compiled Swift network declaration; depends on the two targets above |
| `KernelGenerator` | Host executable that runs the declaration and emits Swift |
| `GenerateGangline` | Build-tool plugin invoking `KernelGenerator` |
| `PluginNumerical` | Consumes generated Swift; depends on `KernelSupport` and upstream Gangline, with the plugin applied |

Shared types and aliases need a dependency available to both stages, not another
package or repository. The generator must not depend on its own generated
numerical target. Shared support code must be buildable for the generator's host;
this experiment does not test a distinct destination architecture or SDK.

The main repository package and its Sources layout are unchanged. Everything
here is an isolated experiment under `Probes/BuildPlugin`, not a public library
product of the parent package.

## What the user declaration looks like

[Program.swift](../Probes/BuildPlugin/Sources/ProgramDeclaration/Program.swift)
imports `GanglineDifferentiation` and `KernelSupport`. It declares symbolic buffer
ports, then uses a small Gangline-like vocabulary:

```swift
let early = p.pull(a)
let shared = early.map(twice)
p.push(into: a).drain(from: p.generate(count: 4, iota))
p.push(into: b).drain(from: shared)
scatter(into: p.accumulate(into: out), indices: [0, 1, 0, nil])
    .drain(from: shared.gather([2, 0, 2, 1]))
```

Here `twice` and `iota` are explicitly named, type-checked scalar descriptors.
The declaration executes on the host to construct a whole six-drain program. It
does not access numerical buffers, execute scalar functions or require the
Swift compiler to interpret arbitrary closure bodies.

The provisional `Pull` and `Push` are symbolic handles, covering only rank-one
Double values and fixed extents. They do not reproduce all upstream generic
parameters, typed failures, dynamic shapes or execution backends. Port binding
and named scalar descriptors remain explicit differences from the execution API.

## One ordinary build

SwiftPM builds the host tool and invokes a declared build command before compiling
the numerical target:

```text
KernelSupport + GanglineDifferentiation + ProgramDeclaration
                         |
                 host KernelGenerator
                         |
               GenerateGangline build command
                         |
                 GeneratedKernel.swift
                         |
              Gangline + KernelSupport
                         |
                   PluginNumerical
```

The generator performs capture, conservative whole-allocation read/write
versioning, overlap/routing checks and source emission in Swift. It launches no
subprocess and needs neither Python nor a recursive package build. The plugin
has explicit generator source inputs and one generated Swift output in its
plugin work directory. The output includes a dependency report as comments.

The emitted file imports Gangline, GanglineSequential and KernelSupport. It
contains concrete sequential drains over caller-owned buffers, ordinary calls to
the named scalar functions and no numerical graph interpreter. The numerical
target imports no capture/declaration module; the script also checks its binary
for capture-module symbols.

This is transformation through an intermediate representation, not editing an
import in place. The original declaration remains a host-target source file;
only generated output is compiled into the numerical target.

## Reproduction

Run from the repository root:

```bash
scripts/probe-build-plugin.sh
```

The script copies the package into a fresh ignored `.build/build-plugin/run.*`
directory, then runs ordinary `swift build --configuration release` commands via
the Linux runner. All declaration/provider mutations happen in that disposable
copy. The tracked package and sibling Gangline sources are not edited by tests.
Logs, baseline generated Swift, plugin output and binaries remain in the printed
artifact directory.

For a single manual build, the same integration can be exercised with:

```bash
scripts/run-linux.sh swift build --configuration release \
  --package-path Probes/BuildPlugin \
  --scratch-path .build/build-plugin/manual --product PluginNumerical
```

That command needs no prior capture script or manually generated source.

## Observed results

| Check | Outcome |
| --- | --- |
| Clean ordinary release build | Builds host tool, captures six drains, emits source and compiles numerical executable |
| Numerical execution | Matches independent explicit loops across two calls over the same caller-owned buffers |
| Initial unchanged rebuild | Relinks the host tool and reruns generation once; output contents are identical |
| Subsequent unchanged rebuild | No generator invocation or numerical compilation |
| Declaration edit: twice to triple | Host declaration rebuilds, generation runs, output calls the new named function, numerical result changes correctly |
| Shared provider edit: triple body multiplies by four | Host/runtime support code rebuilds, generation runs, runtime result changes correctly |
| Two unchanged builds after provider edit | Neither invokes the generator |
| Invalid gather index | Build fails with `Gangline generation failed: gather route out of bounds` |
| Repair invalid declaration | Build regenerates successfully and numerical checks pass |
| Numerical binary symbols | No GanglineDifferentiation, ProgramDeclaration or KernelGenerator symbols found |

After two calls, the accumulated output is `[124,204,300]` initially,
`[136,206,300]` after the declaration change, and `[148,208,300]` after the shared
provider change. The independent control takes its expected scale from the test
invocation, not from generated metadata.

### The initial settling rebuild

The first strict no-op test failed: an unchanged build relinked the generator in
both SwiftPM's plugin-tool preparation and normal build phases and then regenerated
the file. A further unchanged build was quiet. A debug control with build products
on the container filesystem also showed one extra pass followed by a quiet build.
This does not establish the cause or a fix in SwiftPM.

## What this establishes and what remains

For the short-term milestone, there is a working route from a compiled Swift
structural declaration to generated Gangline code in an ordinary build. Named
scalar functions and a shared type alias work across the host/runtime module
boundary. Validation failures stop the build instead of silently accepting stale
generated code.

For the longer-term direction, the host sees all drains before emitting any
numerical code. Its dependency report connects them through buffer versions and
ordering hazards. A future transformation can analyse, differentiate or reschedule
this program without treating each drain as the end of the network. This probe
preserves order; it implements no cross-drain optimization. Symbolic expression
identity still needs to be resolved against input versions to construct the value
graph used for reverse factoring.

A reusable distribution model remains open. This plugin knows its application's
host tool and source-target names. A library package's plugin cannot simply assume
that a dependent application target is a declared tool dependency. The next
packaging design must specify client-owned generator/plugin glue, explicit
declaration inputs, or another supported mechanism; one extra import alone does
not arrange that machinery.

Other limits remain deliberate: no AD rules or residual generation, no general
alias discovery, no arbitrary closure inspection, no source parser/macros, no
shape-polymorphic graph parameters, and no GPU/parallel execution. Separate external
ports assert disjoint allocations; same-buffer views retain their common identity.
Unsupported within-drain overlap is rejected. Scalar symbol/reference agreement
and purity remain trusted contracts. Capturing a pointer does not extend its
lifetime, and sequential accumulation is not an atomic endpoint.

The evidence supports proceeding with the shared-producer AD transformation
through this staging boundary. It does not require further frontend expansion
before deriving the first forward/residual/reverse program.

The later [source compatibility experiment](API-COMPATIBILITY-SPIKE.md) tests the
user-requested import-compatible combinator body and function-macro route. It
supersedes this probe's named-descriptor spelling as the preferred frontend
candidate, while retaining the host-generation/numerical-execution separation.
