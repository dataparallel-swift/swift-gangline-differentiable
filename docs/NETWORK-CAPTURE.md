# Explicit endpoints and capture of a Gangline network

**Audience:** Contributors designing structural capture and differentiation.
**Purpose:** Explore how to capture ordered reads and writes in a Gangline network.

A Gangline Push is an indexed consumer. A drain drives it from a Pull.
Explicit sink structure can expose the destination view, routing and
overwrite or accumulation semantics without choosing an allocation strategy.

View type alone cannot establish storage identity or disjointness. A pointer
capture needs a valid borrow, and Sendable alone does not ensure disjoint
writes or make accumulation atomic.

## Value identity, storage identity and time

A network needs to distinguish a computed value from the memory that currently
holds it. One allocation can hold successive values:

```text
a0 -- overwrite --> a1 -- accumulate --> a2 -- accumulate --> a3
```

Write-thrice has this form. Logical versions make the dependencies explicit
while generated code can reuse one physical buffer. A reverse transformation can
work on versioned values, with residual retention and storage planning accounting
for overwritten information. Functional AD insights remain useful after making
these state transitions explicit; they cannot be applied by treating a mutable
buffer as one immutable value throughout its lifetime.

Lazy reads resolve at execution, not source construction:

```text
source = pull(a)
overwrite a
drain source into b
```

Here the drain reads the newer contents of `a`; constructing `source` did not
save the older value. A collector must model this temporal behavior. It must
also preserve write-after-read dependencies when reusing storage, even if the
new value does not mathematically depend on the old reader's result.

Aliasing requires a contract in addition to numbering. Registering two overlapping
pointers with different IDs is unsound. Views must retain their common allocation
identity and range; separately imported allocations need disjointness guarantees
or checks. Within-drain overlap needs additional semantics: a gather that writes
back over its own source may observe changing values or have concurrent hazards.
A single new version for that drain does not resolve these hazards.

## Probe and reproduction

Run from the repository root with Python 3.10+ and the usual Linux/Podman setup:

```bash
scripts/probe-network-capture.sh
```

The standalone [Python probe](../Probes/NetworkCapture/probe.py) captures a small
structural vocabulary, records ordered drains and emits a separate Swift package.
It does not execute the numerical graph. The shell entry point compiles and runs
the emitted Swift in release mode through the authoritative Linux runner.

Artifacts are regenerated under ignored `.build/network-capture/`:

- `package/main.swift`: concrete Gangline drains and independent loop checks;
- `package/network.txt`: versions and ordering dependencies;
- `package/Package.swift`: upstream-only numerical dependencies;
- `swift/`: build products.

The fixture registers three distinct external buffers, constructs a source of
`a` before modifying it, overwrites `a`, maps it into `b`, gathers from `b` into
a scatter-add destination, overwrites `a` again, reuses `b`, and finally discards
a source. Gather and scatter routes include repeated reads, repeated additive
writes and a dropped write. Scalar expressions are trusted Swift source strings
assumed pure, not parsed or differentiated.

The captured network is:

```text
d0: generated -> a@1; ordered after []
d1: a@1 -> b@1; ordered after [0]
d2: b@1 + out@0 -> out@1; ordered after [1]
d3: b@1 -> a@2; ordered after [0, 1]
d4: generated -> b@2; ordered after [1, 2, 3]
d5: a@2 -> discard; ordered after [3]
```

Dependencies conservatively order accesses to an entire registered allocation.
The graph records previous destination versions as write history; full overwrite
does not necessarily have a mathematical dependency on its old contents.
Partial overwrite preserves untouched contents, and addition reads old contents.
The probe retains statement order and does not use these edges to reschedule.

## Results

Capture checks establish:

- The early source reads `a@1` when drained, rather than `a@0`.
- Reusing `a` follows its earlier reader; reusing `b` follows both consumers.
- Disjoint views of one allocation are accepted and share version history.
- Overlapping input/output views within a drain, shape mismatch, out-of-bounds
  gather/scatter routes and repeated overwrite routes are rejected before the
  graph or version counters change.

The generated program matched an independently written loop control for all
three buffers on two successive calls over the same caller-owned storage:

```text
first:  a=[3,5,7,9], b=[0,0,0,0], out=[112,202,300]
second: a=[3,5,7,9], b=[0,0,0,0], out=[124,204,300]
```

This demonstrates preserved accumulation and buffer reuse without destination
allocation in Push, and compilation without a numerical graph interpreter. It does not measure
allocation counts or throughput: emitted route arrays can allocate, and the
compiler may eliminate the pure discard drain.

## Encoding implications and limits

The probe's ordinary data nodes and value IDs belong to generation. Their runtime
representation in the generator says nothing about dispatch in emitted numerical
loops. An erased node or enum can be appropriate for analysis and source emission
while inappropriate in a numerical execution path.

The sibling finally-tagless probe's `EncTypeAST` retains generic child values for
later interpretations. Its later `EncTypeComposed` instead stores composed
closures while retaining structural types, improving its measured execution at
the cost of retrospective access to operand values. Type structure alone cannot
recover actual buffer identities or runtime routing values. A homogeneous `Self`
algebra, as in the linked
[Swift expression-problem article](https://medium.com/the-swift-cooperative/the-expression-problem-in-swift-248acd53dc5c),
is useful for multiple interpretations, but array operations also vary element
types, domains and polarity.
These observations motivate separating capture/analysis from numerical lowering;
they do not select a permanent Swift representation.

This experiment stages an explicit declaration. It does not extract a graph from
existing Gangline closures, supply a Swift frontend, recover arbitrary sharing,
produce derivatives, capture dynamic control flow or prove that every pipeline
fuses. Its whole-allocation numbering is deliberately conservative. The fixture's
source and sink trees do not yet represent shared unmaterialized producers.

External registrations assert disjoint allocations. The generated entry point
checks lengths but trusts this disjointness; it does not discover actual pointer
aliases. Overlapping source/destination regions are rejected even when a more
precise analysis could permit safe pointwise updates. Bounds and effect contracts
for arbitrary user closures remain outside the probe. Even when scalar arithmetic
is opaque, captures that read other arrays must become explicit dependencies.

## Follow-up: Swift declarations

The [Swift frontend spike](SWIFT-FRONTEND-SPIKE.md) replaces the Python fixture
with compiled Swift declarations and compares two capture representations plus
result-builder syntax. It reuses this experiment's Python validation and emission
engine. The follow-up records named scalar calls and expression identities, and
checks the important distinction between shared expressions and versioned values.
