# Swift frontend capture spike

**Audience:** Contributors choosing the structural declaration frontend.
**Status:** Completed bounded experiment, November 5, 2026. Two representations
and one syntax adapter work for the tested fragment. No production frontend,
AD transformation or performance result is selected by this experiment.

This note owns the frontend comparison and results. The
[network-capture note](NETWORK-CAPTURE.md) owns the underlying endpoint and
mutation discussion; the [working design](AUTOMATIC-GENERATION-DESIGN.md) owns
how these findings inform the differentiation pipeline.

## What the input is now

The input is ordinary, compiled Swift using an experimental structural vocabulary,
not a source file parsed by our own tool. The declarations are in
[main.swift](../Probes/SwiftFrontend/main.swift), with the two representations in
[Frontends.swift](../Probes/SwiftFrontend/Frontends.swift). Named scalar functions
are ordinary Swift definitions in [Scalars.swift](../Probes/SwiftFrontend/Scalars.swift).
The declaration executable constructs a network description without allocating or
reading numerical buffers and without evaluating scalar functions.

The experiment remains staged:

```text
Swift declaration and named scalar references
                |
          ordinary swiftc
                |
     capture executable emits JSON
                |
   previous Python capture/lowering engine
                |
 concrete Swift using upstream Gangline + Scalars.swift
                |
       ordinary Swift release build
                |
       numerical program, no graph interpreter
```

JSON is only the experiment's interchange format. Python still resolves read
versions, validates accesses and emits source; those parts have not been ported
to Swift. A single implementation of the previous capture engine keeps this
comparison about frontend representations rather than competing AD engines.

### A: Generic structs retaining their children

Each combinator constructs a concrete type such as `MapSource<ReadSource>` or
`GatherSource<MapSource<ReadSource>>`. The `SourceExpression` protocol permits
lowering, while its extension supplies the combinator spelling:

```swift
let early = ReadSource(a, in: p)
let shared = early.map(.twice)
p.record(GenerateSource(4, .iota, in: p).into(.overwrite(a)))
p.record(shared.into(.overwrite(b)))
p.record(shared.gather([2, 0, 2, 1])
    .into(.add(out).scatter([0, 1, 0, nil])))
```

The frontend retains child values. Lowering occurs when a source is turned into
a drain statement; node IDs deduplicate the emitted structural records. The
scalar token `.twice` denotes `ScalarFunctions.twice`.

**Advantages:** Concrete compositional structure is accessible before lowering;
Swift infers the nested types, and another interpretation can be implemented
while child values remain available. Unused source declarations are not lowered.
No type-erased source node is needed in the declaration representation.

**Costs:** More node types and protocol machinery. The retained tree alone does
not identify sharing: this implementation still assigns explicit expression IDs.
It ultimately lowers to an ordinary graph to connect separate drains. Compile-time
scaling and a heterogeneous rank/element vocabulary have not been measured.
These structs do not participate in numerical execution, so the sibling probe's
numerical specialization findings do not directly apply to them.

### B: Symbolic handles recording nodes immediately

A source is a small `SourceHandle` containing its program, ID and count.
Combinators append structural records immediately and return another handle:

```swift
let early = SourceHandle.read(a, in: p)
let shared = early.map(.twice)
p.record(SourceHandle.generate(4, .iota, in: p).into(.overwrite(a)))
p.record(shared.into(.overwrite(b)))
p.record(shared.gather([2, 0, 2, 1])
    .into(.add(out).scatter([0, 1, 0, nil])))
```

**Advantages:** Small uniform values, direct access to a named graph and little
frontend machinery. Sharing is an ordinary reuse of a handle. The graph can be
analysed independently of Swift's generic specialization. Uniform handles here
do not entail a numerical interpreter: both alternatives emit identical Swift.

**Costs:** The graph schema must carry and validate structural information that
a generic frontend can retain in types. Eager construction records unused nodes;
this fixture records one deliberately unused map, which would need pruning for a
clean serialized graph. The current handle covers only rank-one Double sources;
a future typed handle design must preserve element/domain relationships rather
than relying on arbitrary casts.

### Result-builder syntax over A

The same generic nodes also work with a statement builder:

```swift
p.record {
    GenerateSource(4, .iota, in: p).into(.overwrite(a))
    shared.into(.overwrite(b))
    shared.gather([2, 0, 2, 1]).into(.add(out).scatter([0, 1, 0, nil]))
}
```

This is a syntax choice, not a third graph representation. The builder collects
drains and preserves their order. Tested host `if` and `for` constructs select
and unroll statements during capture. They do not create runtime branch/loop
nodes and cannot depend on a numerical buffer value that has not been computed.

It reduces repeated `p.record` calls but introduces builder requirements and
another place where host control flow can be mistaken for graph control flow.
The plain statement form remains useful for understanding capture semantics.

## Named scalar boundary

`UnaryFunction` accepts a name and a type-checked `(Double) -> Double` reference;
`IndexFunction` similarly accepts `(Int) -> Double`. The reference checks the
Swift signature during declaration compilation. The descriptor retains only
the name; capture neither evaluates nor serializes the function body.

The lowerer accepts four registered symbols and emits direct calls. The same
`Scalars.swift` file is compiled into both the declaration executable and emitted
package. There is no numerical function-name lookup or runtime provider registry.
A negative fixture verifies that an `IndexFunction` cannot be passed to `map`.

The association between the declared symbol and supplied function reference is
trusted, not proved by Swift. A mispaired descriptor could name a different
function with a compatible signature. Arbitrary captured closures, active scalar
captures and derivative provisioning are outside this experiment. This explicit
boundary is enough to test structural capture without pretending to inspect
Swift closures.

## What identity means

Reusing `shared` retains one expression ID across both consumers and a later
discard. Constructing a second equal-looking map produces a different ID.
This is declared sharing, not common-subexpression elimination or pointer equality.

Crucially, an expression ID is not an immutable value ID. The shared source is
lazy over mutable storage. In this fixture its first two uses read `a@1`, while
its later use reads `a@2`. Reusing the expression must not imply reusing a cached
numerical result across those writes. An AD graph will need to distinguish
expression identity from an evaluation against particular input versions before
factoring reverse work. The spike records the expression graph and per-drain
read versions; it does not implement that subsequent value-graph construction.

Program ownership tags reject mixing registered views or drain statements across
capture contexts. Within one context, distinct external registrations still
assert disjoint allocations; views preserve their parent's storage identity.
These tags neither discover pointer aliases nor establish numerical lifetimes.

## Reproduction and results

Run with host Python 3.10+ and the usual Linux/Podman setup:

```bash
scripts/probe-swift-frontend.sh
```

The checks establish:

- Both representations and builder syntax produce identical access/version
  networks and byte-identical generated numerical Swift.
- The retained-tree variants serialize seven reachable nodes; the handle variant
  serializes eight, including the deliberate unused map.
- One expression ID is reused across three uses; an independently constructed
  equal-looking expression has a different ID.
- Lazy reads, buffer reuse and read/write ordering remain explicit. In particular,
  overwriting `a` follows both consumers of its earlier contents.
- Mutated declarations with overlapping source/destination views, invalid gather
  routes, unknown scalar symbols, duplicate node IDs or foreign views are rejected.
- The compiler rejects supplying a generator descriptor to an element map.
- All three separately built numerical programs match independent explicit loops
  over two calls using the same caller-owned buffers. After the second call:
  `a = [3,5,7,9]`, `b = [0,0,0,0]`, `out = [124,204,300]`.

Artifacts are regenerated under ignored `.build/swift-frontend/`: the capture
executable, each JSON declaration, negative diagnostic log, each emitted package
and separate release build directories. The Swift container has neither Python
nor ripgrep; the runner performs Swift stages in Linux and Python lowering on
the host. The experiment measures correctness and capture behavior, not compile
time scaling, allocation counts, fusion or throughput.

## Other routes and recommendation

A restricted Swift source transform or macro could instead recover structure from
a chosen subset of ordinary Gangline syntax. It could preserve more familiar
surface code, but needs syntax/binding/effect rules and diagnostics. A compiler
integration could access richer semantics with a larger maintenance commitment.
Neither route was implemented or compared experimentally here. Generic structs
and symbolic handles are alternative capture representations; macros and result
builders can be syntax frontends to either, rather than mutually exclusive choices.

For the first whole-network AD slice, symbolic handles are the provisional
simpler choice: the engine already needs named values, effects and dependencies,
and numerical code is emitted separately. Generic structs remain viable if
compile-time operation capabilities or a reusable multi-interpretation frontend
justify their extra machinery. Both passed the same bounded checks; there is no
performance evidence selecting one over the other.

## Follow-up: ordinary package builds

The [build-plugin experiment](BUILD-PLUGIN-SPIKE.md) implements the symbolic route
as a provisional `GanglineDifferentiation` module and moves capture, validation
and emission into a Swift host tool invoked by SwiftPM. This removes Python from
the integrated build path and tests dependency invalidation and failure handling.
