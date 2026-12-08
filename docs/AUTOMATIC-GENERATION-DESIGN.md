# Automatic generation: working design

**Audience:** Contributors choosing and implementing the differentiation pipeline.
**Status:** Working proposal, recorded October 30, 2026, against the validated
benchmark reference. Automatic differentiation is not implemented. This is a starting point for investigation, not a frozen
architecture or public API.

## Starting point and intended boundary

We have a complete handwritten upstream Gangline target with an ordinary primal,
augmented forward, explicit residuals and seeded reverse. Its correctness and
execution costs are established for the bounded shared-producer example. The
[worked split](SHARED-PRODUCER-SPLIT.md) owns its mathematics;
[benchmark guide](BENCHMARK-REFERENCE.md) owns measurement and specialization
evidence and its limits. This validates an execution shape, not a transformation.

The proposal is to separate the transformation engine from user-facing syntax:

```text
Program declaration
        |
        v
Explicit values, scalar expressions and dependencies
        |
        v
Activity, residual demand and reverse transformation
        |
        v
Concrete Swift / upstream Gangline source
        |
        v
Ordinary Swift compilation and numerical execution
```

The intermediate representation belongs to generation. Emitted numerical code
should have concrete dependencies, storage and accumulation, rather than execute
by traversing that representation. This does not mandate one giant function:
separate passes, residual records and concrete numerical regions remain useful.
The [current repository](ARCHITECTURE.md) contains numerical references and the
network core AST, [SSA normalisation](SSA.md) and [primal emission](PRIMAL-EMISSION.md).
Source capture is still experimental.
Generation must not recreate a runtime interpreter as its numerical execution path.

The [core network AST](CORE-IR.md) now models Gangline directly: Pull/Push and
combinator expressions, executing statements and backend arguments, storage
contracts, and embedded Swift syntax. The uncommitted functional-array AST and
macro demo were retired on November 9. Core analysis takes priority over frontend
work. Swift owns scalar types and differentiation can use a separate local
provider; CHAD supplies transformation ideas rather than our source grammar.

### Establish the transformation engine

First write the shared-producer and write-thrice fixture sources in the intended
combinator spelling. Use these to define the smallest structured IR that captures
and regenerates both primals through the bounded frontend. Represent input
identities, symbolic extents, elementary scalar expressions, map, gather,
reduction and endpoint effects explicitly. Represent `sin(p*x)` and squaring
through elementary operations rather than a specialized scaled-sine operation.

Next derive the shared-producer augmented forward, residual schema and seeded
reverse. Neither the declaration nor the generator should contain the sample's
complete handwritten reverse equations. Reusable elementary and array rules are
expected; matching a known program to a canned reverse template would not meet
this objective. A small internal declaration can support engine tests, but does
not replace the user-facing capture route.

### Relation to Fast CHAD and source syntax

Use the [thesis lessons](AD-THESIS-LESSONS.md) for split transformation, sharing,
selective accumulation and residual-demand mechanisms. The input language stays
Gangline-shaped. Preserve SwiftSyntax for scalar functions, routing and type
annotations; bind their captures explicitly rather than implementing a scalar
language or assuming source strings describe all dataflow. A local derivative
provider owns scalar AD and its supported contracts.

The core-to-analysis boundary is now network AST to binding SSA and versioned
storage dataflow. Differentiation, residual selection and execution planning
remain proposed stages. The committed macro
and plugin probes retain build-staging evidence; reconnect them only after the
core boundary is stable.

### Derive sharing, residuals and accumulation

Use explicit value identity to recognize the shared producer. Its two consumers
must contribute to one cotangent before reversing the producer. Derive captured
scalar contributions and their reduction as well as vector cotangents.

Residual selection can initially be conservative, but record the local reverse
demands that justify saved information. This gives later pruning and recomputation
a place to grow. Shapes/routing and their association with the saved execution
must remain explicit. Numerical zero seeds are not an activity analysis.

### Lower to the validated concrete shape

Include a few bounded lowering rules immediately: fuse single-use map/reduce and
gather/reduce streams, preserve the shared materialization, and combine compatible
reverse work. A general whole-DAG optimizer is not required first, but emitting
avoidable square/gather arrays would miss the validated baseline.

Keep each concrete producer visible through its terminal. The specialization
report demonstrates why an opaque stored Pull boundary can retain per-element
dispatch even when allocator counts are zero. The current reference's inline
hints are evidence for this requirement, not a promise that a particular hint
will guarantee fusion on every compiler.

Fused element bodies with explicitly typed bindings are one lowering option;
combinator chains remain another. Preserve sharing, materialization and effects,
and compare the first generated result with the validated reference before
adopting a general emission policy.

Reduction algorithm and floating-point grouping are explicit lowering policy.
The tree and chunked references have matching controls for their respective
groupings; generation must not silently substitute one numerical policy for
another while claiming bitwise equivalence.

### Compile, inspect and extend the generated result

Keep emitted Swift inspectable and compile it as a separate client of upstream
Gangline. Compare it with the handwritten target, independent derivative oracles
and matched loop controls. Check allocation behavior and optimized hot-loop code
as well as elapsed time. Source layout need not match the reference text exactly.

Extend beyond the original example to repeated consumers, independent equal-valued
inputs, duplicate outputs and inactive roots. These distinguish a reusable
transformation from an implementation accidentally specialized to one example.
Preserve snapshot safety, arbitrary seeds and repeated reverse execution.

## Frontend alternatives

Stored upstream Pull closures do not expose their original Swift syntax. A source
frontend or compiler integration must capture structure before that boundary;
an executable symbolic declaration must construct it explicitly.

## Explicit endpoints and mutation across drains

The [network capture discussion and probe](NETWORK-CAPTURE.md) distinguish
combinator structure from storage identity and logical value versions. A sink
can expose its destination without allocating it. The completed bounded probe
captures ordered reads/writes over caller-owned buffers, rejects unsupported
within-drain overlap and emits independently compiled Gangline code. This is
evidence for separating capture from numerical execution, not a selected Swift
frontend or an automatic differentiation implementation. Existing closure-only
endpoints cannot retrospectively reveal the required dependencies.

## Swift frontend experiment

The [Swift frontend spike](SWIFT-FRONTEND-SPIKE.md) compiles ordinary Swift
structural declarations using retained generic nodes or symbolic handles. A result
builder supplies an optional statement spelling. All three produce equivalent
networks and independently compiled Gangline programs with named scalar functions.
Python still performs validation/versioning and emission; no Swift source parser
or AD transformation is implemented. The comparison provisionally favours symbolic
handles for the first whole-network engine slice, while leaving public syntax open.
Expression sharing must be resolved against read versions before treating uses as
one immutable value; sharing an expression does not snapshot its mutable inputs.

## Source compatibility checkpoint (2026-11-06)

The [compatibility spike](API-COMPATIBILITY-SPIKE.md) accepts an unchanged bounded
kernel body under either `import Gangline` or `import GanglineDifferentiation`.
A function-level `@Reify` macro supplies scalar syntax while keeping ordinary
map/contramap/gather/scatter spelling. Source preprocessing produces identical
numerical code but, in the tested build arrangement, needs explicit preparation
before host-tool compilation. Macro expansion works inside the host dependency
build and is the provisional preferred route.

Captured scalar and routing parameters remain runtime arguments in emitted Swift;
no closure symbol lookup or handwritten function wrapper is needed for this
fixture. A tested default-argument macro does not receive the sibling closure.
Neither syntax capture nor a closure identifier supplies a scalar derivative rule.

The intended evolution is a differentiation-request annotation, for example
`@GanglineDifferentiable(..., wrt: ...)`, backed by capture and transformation in
the build-plugin pipeline. `@Reify` is experimental machinery, not a required
second annotation in that proposed API. The spelling, forward/reverse selection,
active-parameter syntax and generated entry-point names remain undecided. Capture
at build time must preserve numerical runtime arguments rather than specialize
silently to the host capture invocation's values or shapes.

## Required initial fixtures

Keep at least these two complementary fixtures as the implementation grows:

| Fixture | What it establishes | Existing reference |
| --- | --- | --- |
| [Shared nonlinear producer](SHARED-PRODUCER-SPLIT.md) | Materialization, shared value identity, reductions, gather/scatter-add, scalar capture contributions and explicit residuals | Executable ordinary Swift primal and handwritten forward/reverse, correctness controls and benchmarks |
| [Write thrice](WRITE-THRICE-FIXTURE.md) | Successive writes to one allocation, overwrite versus accumulation, repeated destinations and execution-time read versions | Executable upstream Swift integer/floating-point primals, handwritten split and independent correctness controls |

The integer write-thrice original is a capture/effect test. Its floating-point
companion tests differentiation through the same mutation pattern. These do not
require arbitrary Swift bodies, a general alias solver or a whole-DAG optimizer.

## Local derivative providers and later growth

Begin with elementary scalar and array rules. Keep local derivative provision
separate from structural wiring so compiler AD, explicit forward/residual/reverse
rules or another scalar provider can be introduced later. Transparent support for
arbitrary existing Double functions is a separate problem, not an initial promise.
No requirement to wrap each scalar function in a struct is selected here.

Residual pruning, save/recompute policy, workspace reuse, larger-scale fusion and
scheduling can grow incrementally. Higher derivatives, parallel reverse and GPU
execution require their own contracts and evidence. The first milestone needs a bounded set of transformation rules.

## Storage and reverse interface boundaries

Safe `inout` array borrowing helps establish ownership boundaries, but does not
prove arbitrary endpoint mappings disjoint. Storage identity, snapshot versus
current-contents reads and physical overlap remain explicit analysis inputs.
Distinct SIMD lane indices can still rewrite the same physical element.

## First proposed checkpoint

Capture a bounded source kernel, recover its storage effects and emit an
ordinary Gangline primal. Then derive an augmented forward and seeded reverse
for the shared-producer fixture and compare them with independent controls.
