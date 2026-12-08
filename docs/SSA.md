# Binding SSA and storage versions

**Status:** Implemented for handwritten network IR.
`try program.normalized()` validates the source structure and returns a separate
`NormalizedProgram`. Its `prettyPrinted` property displays bindings, structured
results, versions and dependency edges. The [source IR](CORE-IR.md) remains the
input language; normalization does not mutate it or execute Swift fragments.

Implementation lives in [SSA/Normalized.swift](../Sources/GanglineIR/SSA/Normalized.swift)
(representation), [SSA/Normalize.swift](../Sources/GanglineIR/SSA/Normalize.swift)
(binding and region traversal), and
[SSA/StorageEffects.swift](../Sources/GanglineIR/SSA/StorageEffects.swift)
(terminal footprints and storage analysis).

## Immutable bindings, live storage

Every parameter, let, var initializer and assignment receives a distinct SSA
binding identity. A mutable source binding maps to its current definition; the
right-hand side of an assignment uses the preceding environment. Typed value,
Pull and Push identities and optional Swift type annotations are retained.
Original names are descriptive metadata, not identity.

A fragment retains its original Swift syntax and exact reference occurrences;
their `SwiftReference.binding` fields point to the current SSA values. Nothing
textually replaces identifiers or member names. Emission must choose hygienic
names and rewrite exactly those occurrences, rebuilding reference metadata if it
keeps the rewritten fragments. This pass does not produce independently compilable
Swift expressions: their printed source spelling still uses original names.

Handle construction stays at its original operation. Terminals reference immutable
handle definitions; footprint analysis follows those definitions without inserting
another runtime construction. Scalar value identities are fixed at construction,
not recopied when a terminal uses the handle. This does not imply deep copies of
reference objects. Hidden storage access/mutation inside arbitrary scalar Swift
remains outside the supported boundary.

Implicit closure capture of a mutable IR value is rejected: changing its reference
to an SSA value would silently invent snapshot semantics. A frontend can normalize
an explicit capture initializer such as `[saved = value]` with the initializer's
exact free reference and closure-local uses of `saved` left inside Swift syntax.
Shorthand `[value]` uses a token rather than a DeclReference occurrence in SwiftSyntax;
the frontend must expand it before constructing this core representation. Nested
capture lists do not snapshot enclosing closures. General closure capture/effect
analysis is not implemented here.

By contrast, declared endpoint storage reads are live at terminal execution under
the [borrowed storage boundary](STORAGE-CONTRACTS.md). Constructing a Pull over h
before a drain writes h does not bind the Pull to h's entry contents. Both later
consumers read the produced version:

```text
construct shared = pull(h)           // no storage read
T1: map(pull(x)) -> drain(h)         // x.v0 -> h.v1
T2: map(shared) -> reduceTree(y0)    // reads h.v1
T3: gather(shared) -> reduceTree(y1) // reads h.v1 again
```

The same traversal follows zip, map, gather, contramap auxiliary producers,
contrazip, scatter and lazy segmentedReduce. Segment source reads bind at each
consuming terminal. Offsets, initial value and combining syntax remain at their
construction site; no segmented result is materialized automatically.

## Versions and terminal effects

A `StorageVersion` is a logical resource ID plus a generation. Entry contents are
v0. Each potentially writing terminal creates one result version per affected
resource; no buffer allocation, snapshot or copy is implied. The output retains
endpoint regions, composed routing contracts, write behavior, backend, try/await
syntax and reduction algorithm/arguments. Workspace clobbers are writes, too.

`NormalizedOperationKind.terminal(Terminal, effects:)` pairs each terminal with
its common effect summary. `TerminalEffects` records reads with a reason and
writes with previous/result versions. Full whole-element initialization/overwrite kills the old value only
when the view and every restricting route establish full coverage. Bounds alone,
injectivity alone, partial coverage or unknown coverage never establish a kill.
Full coverage is relative to Gangline's complete terminal iteration domain and
shape contracts; normalizing metadata does not check runtime shapes.

Partial writes retain a whole-resource preservation dependency. Accumulation
retains an old-destination read. For preservation/workspace records, the region
and routes identify the write whose untouched complement survives; they are not
a precise read set for that complement. This first pass does not perform
subresource SSA or compute complement views. Full overwrites still carry write
ordering/anti-dependencies, even when their old *value* is dead.

For write-thrice the output progresses through v1 (full overwrite), v2 (routed
accumulation reading v1) and v3 (accumulation reading v2). Collective scratch
advances independently; a full scratch clobber does not read its entry contents.
A swallowed failure (`try?`) conservatively preserves entry contents and marks
writes conditional, because a later statement can run after incomplete execution.

## Structured control and dependencies

A normalized region is an ordered list of operations, with nested regions for a
conditional. Both arms start with the same binding/storage environment. The
predicate is evaluated once at its source position, and only one arm executes.
Changed outer bindings get typed `BindingJoin` results; changed storage gets
`StorageJoin` results. An unchanged arm supplies the entry identity/version. Equal
arm identities need no join. Branch locals do not escape. No liveness-based join
elimination is attempted.

```text
entry x.v0
if flag {
    overwrite x -> x.v1
} else {
    // x.v0
}
x.v2 = region result(then: x.v1, else: x.v0)
drain preconstructedSourceOfX       // reads x.v2
```

A join is selection of the executed region's result, not a buffer copy or eager
select of both computations. Structured results suffice here; flat basic blocks
and phi nodes are not required.

Operations carry deterministic dependencies:

- `value`: immutable definition used by an expression or exact Swift reference.
- `read`: producer of a storage version that the operation reads/preserves.
- `write`: preceding writer of a resource, including full overwrite ordering.
- `anti`: preceding readers which must finish before a later write.
- `order`: preceding operation completion in the same executed region.
- `entry`: entry into the enclosing conditional, rather than its completion.

These form a hierarchical dependency representation, not a flat graph of atomic
operations: a conditional's completion/results also depend structurally on the
selected arm. Dependencies naming branch-local readers outside that region are
conservative may-dependencies, discharged only for the executed arm. `entry`
distinguishes region entry from result availability and avoids interpreting arm
ordering as a cycle through conditional completion.

All source operations retain order, including construction fragments whose effects
are opaque, checks that may fail and predicate evaluation. The pass establishes
no permission to move or duplicate opaque Swift. Checks add read dependencies and
anti-dependencies for later writes without advancing storage versions. A check
inside a branch stays there. Conditions must obey the bounded frontend's passive
predicate/effect contract; mutable storage reads cannot be hidden in scalar syntax.

## Contract use and conservative rejection

The pass trusts supplied evidence; it does not validate routes or pointer ranges.
Any distinct resources that may be accessed in a kernel must have supplied
physical disjointness when either is written. This applies across terminals and
branches too. Read-only/read-only aliasing remains valid and does not merge inputs.

Within a terminal, recognized same-index updates need equal supplied view keys,
whole-element physically disjoint views, and matching bounded, injective route
keys. Equal syntax or absent keys are insufficient. Reduction-domain source reads
cannot masquerade as the corresponding same-index output read. An execution's
supplied independent-access contract can establish safe accesses directly.

Branch-selected network handles retain explicit SSA joins. Footprint analysis
conservatively considers their possible definitions; it does not run a predicate.
Destination alternatives produce may-write versions, preserving buffers not
selected on some paths. Only full writes on every alternative can kill an old
value. Alternative region records sharing one result version do not mean multiple
runtime writes. Correlations between separately selected handles are not solved;
this can conservatively reject otherwise safe programs. Candidate footprint
expansion is bounded at 256 alternatives and reports an explicit error beyond it.

Other explicit failures include unknown write execution safety, custom write
semantics, multiple writes to one resource within a single candidate terminal,
and network parameters without endpoint contracts. A caller can use explicit
contracted endpoints instead of uncontracted Pull/Push parameters. Routing with
zero runtime work is not evaluated from Swift text: it conservatively keeps a
may-write version unless the supplied contracts establish more. Numerical policy
and serial execution are retained even when dependencies look independent.

## Evidence and next boundary

The tests cover shared producers, repeated writes, conditional joins, and
synthetic partial and component overwrites. [Primal emission](PRIMAL-EMISSION.md)
consumes this representation. Source capture and derivative generation are
separate future steps.
