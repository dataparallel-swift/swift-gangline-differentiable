# Borrowed storage, views and disjointness

**Audience:** Contributors settling the core-to-SSA/AD boundary.
**Status:** The core represents these storage contracts and [SSA normalization](SSA.md)
consumes them. Runtime checks and cotangent views remain future work.

The [core IR](CORE-IR.md) describes a kernel inside already-established borrowing
scopes. Storage handles refer to stable backing storage until the kernel and all
its backend work finish. Allocation, CoW uniqueness, borrowing and destruction
belong to the caller/wrapper. Mutable resources cannot detach or rebind their
backing storage halfway through the kernel. A future MultiArrayBuffer can fit
this boundary if its view/factory supplies the same guarantees; no particular
container implementation is assumed. This simplifies forward execution semantics;
it does not remove the reverse's need for old values. Residuals that survive the
borrow must own the required values/coefficients or support valid recomputation,
rather than retain pointers to buffers that will be reused.

## Why the boundary is a contract, not a Sendable consequence

This is valid upstream Gangline code in principle:

```swift
var a = [1.0, 2.0, 3.0]
let source = Pull<1, Never, Double>(from: a)
// Mutating a now can detach its storage. source retains the old Array value.
```

The initializer takes its collection argument by value. Its closure captures
that immutable argument, not the caller's var binding. The caller's subsequent
mutation is therefore not a prohibited captured-var access. The [boundary tests](../Tests/UpstreamSplitReferenceTests/StorageBoundaryTests.swift)
check both the CoW snapshot and the live borrowed-pointer read after a write.

Within this IR boundary, every declared mutable-storage read is a live read at
the terminal, even if its Pull was constructed earlier. We exclude a snapshot
that must outlive writes to the corresponding mutable value. Read-only inputs
and routing can be borrowed from collections: no detach/write occurs inside the
kernel, so no snapshot timing distinction is needed there. For a future frontend,
normalizing such inputs requires their read-only/lifetime contract; arbitrary
collection syntax alone does not prove it.

Swift 6 @Sendable checking helps exclude mutable local-variable capture in
Gangline closures. It does not prove scalar purity or forbid mutable state behind
a reference. Capture lists and arbitrary opaque Swift code still need the
frontend's scope/effect rules. Buffer lifetime and alias safety remain separate.

## Future value-semantic storage

An explicit storage-semantics contract (`reference` or `value`) is a useful future
extension. It describes the observable behavior of a storage handle or endpoint
factory, rather than inferring that behavior from a Swift type's spelling or
whether it is a struct or class. Known factories could supply that contract;
other integrations would need an annotation. The current kernel subset assumes
reference semantics throughout and does not yet encode or support the value case.

The distinction alone is insufficient for value-semantic capture: the source AST
must also identify where the logical value was copied/captured. For example:

```swift
let old = a
overwrite(&a)
let source = Pull<1, Never, Double>(from: old)
```

Here the relevant value is fixed at `let old = a`, before Pull construction.
Later SSA must preserve that value's identity across the write, even if its CoW
implementation initially shares physical storage with a. Reference-semantic
endpoints instead read their backing storage when the terminal executes.
Recognizing Array could supply a known contract, but arbitrary syntax cannot
establish it. Supporting value capture, detach and their versions is a later
extension; this slice should neither implement them nor silently treat them as
live reference reads. Value semantics also does not imply a deep copy of mutable
objects held inside elements.

## What a view means

A view relates an endpoint index to a logical part of a resource. Gather/scatter
routing composes with that view. It is not necessarily a contiguous pointer
slice, and need not describe physical storage layout.

For a whole element view, index i denotes resource element i. For a lane view,
index (i, lane) denotes one component of element i. A SoA field view might select
one logical field whose values are held in a separate physical buffer.

There are three useful examples:

1. **Same-index update:** `a[r[j]] = f(a[r[j]], x[j])`. If r is in bounds and
   injective, and the element view has disjoint physical accesses, each iteration
   reads only its own destination. No whole-array copy is needed for execution.
   Nonlinear AD may still need old values or coefficients for the reverse.
2. **Partial overwrite:** `a[r[j]] = x[j]`. Unique r permits a simple overwrite
   transpose: gather the outgoing cotangents for x, clear the selected a
   cotangents and preserve the others. Injectivity does not establish full
   coverage. A whole-buffer kill also needs a full-coverage fact.
3. **Lane assignment:** `a[node[j]][lane[j]] = x[j]`. Unique (node,lane) pairs
   establish logical overwrite uniqueness. The current SIMD adapter nevertheless
   reads/rewrites an entire node, so different lanes can race physically. A serial backend can order those accesses. A future SoA lane adapter may have a
   different physical-disjointness contract.

Efficient AD needs a view that can be applied to the cotangent resource: select
its corresponding logical elements/components and build the dual Pull or
accumulating Push. This is not copying primal byte offsets; cotangent types and
layouts may differ. A supplied view factory/transpose contract can do this without
a general layout solver or scalar indexing analysis.

The minimum useful view facts are: logical selection, whether the terminal covers
the whole resource, bounds/injectivity of composed routing, and the physical
access footprint needed for execution safety. These are separate facts. The
core records these through ViewContract and RoutingContract alongside the opaque
StorageRegion.mapping syntax. A supplied ViewContract.key relates equivalent
view mappings/domains within one resource; route identity alone does not relate
two endpoint views. Equal mapping text is not a proof of any of them.
A retarget fragment names a future view-provider operation; no cotangent-view
implementation or code emission is provided by this slice.

## Disjointness and the small supported subset

For distinct logical resources, the useful execution invariant is that a write
cannot overlap another resource's reads or writes. Read-only/read-only overlap
need not be prohibited. Read-only sharing does not merge independent AD input
bindings; their identities must remain distinct. Views that intentionally share storage must name their
common resource, rather than accidentally appearing as unrelated resources.

For example, a source buffer and a destination starting one element later in the
same allocation overlap. A serial forward copy may then repeatedly read its own
previous write; a parallel copy may race. Treating this as a pure map of the
initial source would change the program. The initial transformation should reject
this case, not silently insert a snapshot and claim equivalent semantics.

We do not need a general alias solver to start. Known factories can establish
storage relationships; raw contiguous-buffer entry checks can compare the
accessible byte ranges once outside the hot drains. SoA factories can supply
component-range/disjointness contracts. Sharing an allocation does not by itself
mean those ranges overlap. Compiler-proved borrowing facts can also help, but
unsafe pointers alone do not carry those proofs.

For shared-resource access within one terminal, support the known safe cases:
identical injective read/write routing for elementwise updates, serial colliding
accumulation, and the current serial lane-assignment adapter. Arbitrary
within-terminal loop-carried overlap is outside this initial subset. Normalization
recognizes matching view/route identities, or consumes a supplied
Execution.overlapSafety contract for iteration-local/component-preserving cases.
A serial backend alone is insufficient evidence of that property.

## Handwritten IR inputs and limits

The [handwritten networks](../Tests/GanglineIRTests/HandwrittenNetworks.swift)
include a routed overwrite that leaves unselected elements intact and an adapter
that writes the second component of a pair while reading the whole pair to
preserve the first. The first example separates routing uniqueness from full
coverage. The second separates logical selection from physical access.


[HandwrittenNetworkTests.swift](../Tests/GanglineIRTests/HandwrittenNetworkTests.swift)
checks the structure and identities of the shared-producer and write-thrice
fixtures.
[SSA tests](../Tests/GanglineIRTests/SSATests.swift) normalize the same inputs and
check versions, structured results and conservative dependencies. Neither suite
executes these ASTs, proves routing facts or implements dual views. They now supply explicit
coverage/view-provider hooks, borrowed/workspace provenance, disjointness
obligations, routing evidence and serial terminal safety. The named retarget
providers are illustrative hooks, not existing runtime functions. Declared facts
must be established by the integration before an analysis relies on them. Independent numerical references provide correctness oracles for generated code.
