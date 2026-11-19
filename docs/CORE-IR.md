# Core IR: Gangline expressions and executing statements

**Audience:** Contributors implementing capture, network transformation and emission.
**Status:** Hand-constructed AST, reference/contract validation and
printing. A separate [SSA pass](SSA.md) normalizes it, and the
[primal emitter](PRIMAL-EMISSION.md) produces ordinary Gangline Swift. No source
frontend or AD yet.

The grammar is defined in [Syntax.swift](../Sources/GanglineIR/Syntax.swift).
It models Gangline's interfaces and operations, rather than a functional array
language or a scalar differentiator.

## Syntax boundary

```text
value ::= reference(ValueID)
        | swift(fragment)

pull ::= reference(PullID)
       | endpoint(PullEndpoint)
       | map(pull, transform)
       | zip(pull, pull, ...)
       | gather(pull, shape, index, routingContract)
       | segmentedReduce(pull, offsets, initial, combining, semantics)

push ::= reference(PushID)
       | endpoint(PushEndpoint)
       | contramap(push, [pull, ...], transform)
       | contrazip(push, push, ...)
       | scatter(push, shape, index, routingContract)

initializer ::= value(ValueBinding, value)
              | pull(PullBinding, pull)
              | push(PushBinding, push)

assignment ::= value(ValueID, value)
             | pull(PullID, pull)
             | push(PushID, push)

statement ::= let(initializer, body)
            | var(initializer, body)
            | assign(assignment)
            | sequence(statement, ...)
            | conditional(value, thenStatement, elseStatement)
            | check(fragment, [readRegion, ...])
            | terminal(operation)

terminal ::= drain(pull, push, execution)
           | reduceTree(reduction)
           | reduceChunks(reduction, chunkCount)
```

`Program.body` is a recursive `Statement`. Bindings scope over their body;
sequence orders its children without leaking a child's bindings into siblings.
An empty sequence represents an empty body. Parameters and let bindings are
immutable; var bindings permit assignment. Symbol IDs are globally unique within
one program and independent of debug names.

The grammar separates `ValueExpression`, `PullExpression` and `PushExpression`.
Only Pull-producing operations occur in Pull expressions and only Push-producing
operations occur in Push expressions. Drains and reductions have a Pull source
and Push destination. These requirements are enforced by Swift when constructing
the AST; there is no `NetworkKind` tag or runtime polarity check.

`Binding<E>` and `Reference<E>` share metadata/identity implementation across
categories; their aliases include ValueBinding/PullBinding/PushBinding and
ValueID/PullID/PushID. `BindingInitializer` pairs each binding with a matching
expression once; both let and var use it. `Assignment` pairs each typed target
with a matching value, without repeating declaration metadata. Program parameters
use a heterogeneous `Parameter` sum. No Swift payload-type inference is involved.

For example, a borrowed producer handle can be named and then drained:

```swift
let input = PullBinding(SymbolID(0), "input")
let output = PushBinding(SymbolID(1), "output")
let shared = PullBinding(SymbolID(2), "shared")
let body = Statement.letBinding(.pull(shared, .reference(input.id)), body:
    .terminal(.drain(
        source: .reference(shared.id),
        destination: .reference(output.id),
        execution: execution
    )))
// Program parameters would be [.pull(input), .push(output)].
```

Typed IDs do not prove scope: constructing PullID from a value binding's raw
SymbolID does not make it a declared Pull. The validator preserves category in
reference lookup and still rejects duplicate raw identities across categories.
It also checks assignment mutability; that property is not encoded in these types.

A `Statement.conditional` retains its condition as a ValueExpression and both
branches as Statements. An absent source `else` is represented by an empty
sequence. The numerical meaning is to evaluate the condition once on entry and
execute only the selected branch. Swift owns checking that the emitted condition
has type Bool; the core does not evaluate it, infer purity, or specialize a branch.
Branch-local bindings do not escape to the sibling branch or continuation;
assignments may target mutable outer bindings in all three categories. IDs remain
globally unique even between exclusive branches. Validation visits both branches,
including branches with a literal false condition.

The accepted boundary is a kernel inside already-established borrows of stable,
reference-semantic storage. CoW detachment and array snapshots spanning writes
are outside that boundary. [Storage examples](STORAGE-CONTRACTS.md) explain the
precise restriction, view/alias requirements and the audited production subset.

Pull and Push construction describes lazy indexed producers and consumers.
Combinators compose those interfaces, and scatter returns a Push expression.
`Statement.terminal(Terminal)` executes them with a supplied backend. Its cases
are drain, reduceTree and reduceChunks; bindings, control flow and ordered checks
remain statements. Reduction cases retain cross-element combining and workspace
semantics rather than being encoded as pointwise drains. Binding a
Pull does not snapshot its elements or bind them to a storage version.
Construction expressions themselves retain their Swift behavior; no purity or
allocation claim is inferred merely because they construct a Pull or Push.

Execution preserves backend/context syntax, await and try mode. The IR does not
select a backend or infer parallel safety. An executing collective may contain
several joined passes; a statement is not necessarily one backend launch.

## Lazy segmented reduction and ordered validation

The provisional node accepts an identity and an associative combining
operation. Bounds, identity and associativity are obligations of the caller.

`Statement.check` fills the narrow validation-statement gap. It preserves an
expression (including any try syntax) and declared read regions at its original
position in its conditional region. The supplied contract allows read-only
validation and failure, not storage mutation, hidden network execution or general
incidental effects. It does not write a new storage version, but its possible
failure still constrains ordering. Structural validation checks supplied captures
and resource references; a frontend must establish the helper's read-only contract
and complete reads before accepting the call. Checks over passive scalar inputs
can have no storage regions. No check is evaluated by the core.

## Swift fragments and optional types

[SwiftFragment.swift](../Sources/GanglineIR/SwiftFragment.swift) wraps
`ExprSyntax` and `TypeSyntax`. A binding's type annotation is optional. The core
retains source spelling; it does not infer types, resolve overloads, inspect
payload layout, check conformances or synthesize scalar derivatives.

Constants, scalar arithmetic, tuple construction/projection, closure parameters,
indexing inside scalar functions and type relationships remain Swift syntax.
There are no `Primitive`, `ValueType`, `Destination`, scalar literal, tuple,
projection, unit-value or materialization nodes in the network language.

A fragment also carries exact `DeclReferenceExprSyntax` occurrences mapped to
surrounding value bindings through `ValueID`. Network references cannot be
supplied as Swift captures. That preserves the connection between captured scalar
parameters and the network while distinguishing captures from same-named local
Swift variables. It is not a name-to-string substitution scheme. The frontend
must supply complete and correct references; the core cannot discover omitted
captures or resolve arbitrary Swift lexical scope for it. Exact references alone
also do not establish by-value versus by-reference closure capture or capture
timing; the frontend/analysis must account for the retained Swift capture syntax
before assigning versions or converting captures to explicit scalar arguments.

For map/contramap functions, a later local derivative provider owns differentiation
and required constraints. Swift AD would be requested through compiled generated
Swift; another provider could transform syntax. Captured active values must be
included in that interface. Hidden array reads, mutation and arbitrary raw
endpoint derivatives need explicit supported contracts or frontend rejection.
They are not made differentiable merely by retaining their syntax.

The frontend/emitter must preserve the surrounding imports, generic parameters,
aliases and lexical context needed by the fragments. No standalone fragment is
assumed to be a complete, well-typed Swift program. Until an expression/function's
effects or purity are established, an optimizer must treat its behavior
conservatively rather than move or duplicate it freely.

## Storage contracts without container assumptions

`StorageID` identifies a logical resource. It is distinct from a binding ID,
endpoint object, physical address or allocation. A resource can be backed by a
raw buffer, an Array, a Multiarray/SoA layout or another endpoint factory. No
container, rank or payload-type universe is imposed by the core.

[Contracts.swift](../Sources/GanglineIR/Contracts.swift) defines the facts later
passes consume:

- Resources declare unknown provenance, a borrowed parameter handle or a
  caller-provided workspace handle. These identify provisioned resources; they
  do not allocate memory or establish parameter activity.
- `DisjointStorage` relates two resources' accessible physical ranges. No entry
  means unknown. Read-only aliasing need not be excluded or merge AD input roots.
- A region's `ViewContract` records an optional supplied view key and logical selection (whole elements, component,
  custom or unknown), coverage of the backing logical resource, physical access
  footprint and an optional cotangent-view retarget provider. Region mapping
  syntax alone proves none of these properties. Matching non-nil keys assert
  equivalent view indexing/domain within a resource; absent keys do not establish
  identity, even for whole-element views.
- Each gather/scatter carries a `RoutingContract`: optional explicit route key,
  bounds and injectivity evidence, and coverage of the immediate input/destination
  view. Equal keys assert the same mapping over the same domain within a program;
  they are supplied identities, not hashes of Swift text. Composed routing still
  needs analysis; full view coverage alone does not establish a full terminal write.
- Execution carries unknown, serial or independent-access safety. This is a
  contract about the supplied backend and accesses; the core does not infer it
  from backend spelling or infer physical independence from logical uniqueness.
  `Execution.overlapSafety` separately records supplied evidence of iteration-local
  overlap or enclosing-element reads solely preserving untouched components;
  it does not authorize concurrency. See [normalization](SSA.md) for consumption.

`Evidence` is unknown or supplied with a description identifying the factory,
caller obligation or entry check. Validation checks the references and shape of
these declarations, not their truth. Coverage/selection tags are also supplied
contracts. Missing facts remain unknown; no resource pair is implicitly disjoint.
Retarget fragments are symbolic hooks, not implemented view-provider APIs.

A Push write contract records initialization, overwrite, accumulation or a custom
behavior needing further treatment. Accumulation implies an old-destination
read, but not atomicity. Scatter changes the accessed indices while preserving
the underlying endpoint's behavior. A discard Push can declare no storage
accesses; a custom Push can declare several. Collective workspace regions are
clobbered according to that collective's internal schedule.

The contracts are supplied facts, not properties inferred from constructor
syntax. A storage-binding frontend must validate or require them before using
them for transformation or motion. Within-drain read/write overlap, initialization,
routing collisions, lifetime and concurrent access still need analysis or caller
obligations. SoA/SIMD views can make distinct logical indices overlap physically.

Materialization is a storage provisioning decision plus a drain and a later Pull
from that storage. A drain does not allocate by itself. Convenience constructors
such as `Array(pull, using:)` need lowering with their allocation/lifetime
semantics when a frontend supports them; the core does not equate them with a
bare drain or make Push own allocation.

## Validation and inspection

[ValidateStructure.swift](../Sources/GanglineIR/ValidateStructure.swift) checks
typed reference scope, unique IDs, mutable assignments, declared storage and
provenance references, non-self disjointness declarations and zip/contrazip
arity. For supplied Swift references it checks that the binding is in scope,
that the referenced syntax occurrence belongs to the fragment, and that one
occurrence is not mapped twice or placed in a member-name position. It does not
prove the capture list complete, that a reference has the right Swift type, or
that its declared effects are true. Swift capture metadata accepts only ValueID;
hidden network composition must be lowered to network nodes instead. Value
handles can still hide effects; complete capture/effect information is a
frontend obligation.

[Pretty/Text.swift](../Sources/GanglineIR/Pretty/Text.swift) prints constructor
forms with `%id` bindings, `$id` resources, original Swift syntax and captured
reference locations, including provenance, disjointness, view/routing facts,
execution safety and reduction semantics. This is an inspection format, not
emitted numerical code, a trace or an SSA representation.

[Pretty/Mermaid.swift](../Sources/GanglineIR/Pretty/Mermaid.swift) provides the
source-network diagram projections. The default overview collapses immutable
aliases and simple endpoints; the detailed view retains handle references,
captures and declared storage access. Both group inline pipelines by terminal.
[Diagram instructions](IR-DIAGRAMS.md) own export/render commands and the legend.
This view has no SSA storage versions or inferred fusion decisions.

The [tests](../Tests/GanglineIRTests/NetworkTests.swift) construct small networks
covering both endpoint polarities, composition, routing, discard sinks, SoA
contracts, runtime reduction arguments, optional types, var assignment, lexical
scope, exact captures and printing. SwiftParser is only a test helper. The
existing numerical reference programs remain separate validation targets.

[Check tests](../Tests/GanglineIRTests/CheckTests.swift) cover ordered checks inside
branches and capture/resource validation. [Segmented reduction tests](../Tests/GanglineIRTests/SegmentedReductionTests.swift)
cover explicit lazy source dependencies, reuse after an overwrite, scalar captures,
unknown algebra and retaining unevaluated offset syntax. These are structural
checks; no numerical evaluator or segmented derivative is implemented.

The [compiler fixtures](../Tests/GanglineIRTypecheckFixtures/Valid.swift.txt) and
[scripts/check-ir-grammar.sh](../scripts/check-ir-grammar.sh) check that a valid
network compiles and invalid polarity, initializer/assignment pairing, network
capture metadata and opaque Swift network escapes are rejected by Swift itself.
The negative fixtures intentionally have a .swift.txt extension so SwiftPM does
not compile them as part of a normal test target.

## Supported source boundary

The current core accepts only the statement and expression cases above. A future
bounded frontend must diagnose unsupported constructs before constructing this
AST; it must not disguise them as scalar Swift fragments.

| Construct | Current boundary |
| --- | --- |
| Structured conditional statements | Represented, structurally validated and normalized with structured SSA results; both-branch capture, runtime emission and AD remain later tasks |
| Loops over executing statements | Unsupported; time loops remain outside the first kernel |
| Lazy segmented reduction | Explicit provisional Pull node with source, offsets, initial, combining and algebra; capture/lowering/AD remain later work |
| Scan, segmented expansion and executing segmented collectives | Unsupported; require explicit cases when their APIs/contracts exist |
| Read-only validation | Explicit ordered check with declared reads; helper contracts and runtime execution belong to later integration |
| General incidental statements, logging or defer | Unsupported; the check case does not admit arbitrary effects |
| Unknown scalar calls / endpoint construction effects | Syntax retained; no purity assumption; later analysis must preserve ordering and prohibit speculative duplication/motion |
| Hidden network composition/effects inside scalar syntax | Unsupported; capture metadata cannot name network handles; globals, helpers and omitted captures need frontend contracts/rejection |
| Raw endpoints without established effects/view or derivative rules | Representable for inspection; transformation must refuse unsupported requirements rather than guess |
| CoW detach or value snapshots across writes | Outside the current reference-semantic borrowed kernel |

This is a source representation, not a certificate of transformability. Structural
validation succeeding does not authorize SSA reordering, parallel execution or AD.

## Analysis pipeline and relation to CHAD

```text
Gangline source
      |
      v
Network AST + endpoint contracts + Swift fragments
      |
      v
Binding SSA + versioned storage dataflow
      |
      v
Activity / transpose / residual planning
      |
      v
Scheduling / fusion / storage planning
      |
      v
Concrete Gangline / Swift
```

Var assignment versions handle values; executing statements version the storage
contents accessed through those handles. The latter is a memory-SSA problem,
with alias/view and partial-write obligations. A let-bound Pull can read different
storage versions in different drains. SSA does not by itself prove within-drain
safety or choose retained primal values, cotangent allocation or residuals.
[The implemented normalization pass](SSA.md) validates supported access contracts
and preserves order. The earlier [network capture probe](NETWORK-CAPTURE.md)
retains staging evidence.
