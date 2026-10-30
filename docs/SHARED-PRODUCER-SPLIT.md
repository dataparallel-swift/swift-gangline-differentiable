# Shared nonlinear producer target forward and reverse programs

The public mathematical boundary is:

```text
forward(inputs) -> (outputs, residuals)
reverse(residuals, outputCotangents) -> inputCotangents
```

Swift entry points may additionally accept caller-owned workspace. Explicit data
crosses the split; no per-element pullback closures or borrowed raw pointers
survive it. Analytic local derivative rules suffice initially. Swift AD, custom
split rules and other local providers can be introduced behind the same boundary.

## Logical program and identities

Inputs are `x: [Double]`, shared scalar `p: Double` and fixed inactive routing
`index: [Int]`. Let `N = x.count` and `M = index.count`. Every index must be in
`0..<N`. Empty input is valid only with an empty gather.

```text
v0 = input x
v1 = input p
v2 = R0.mapScaledSin(v0, v1)       h[i] = sin(p*x[i])
v3 = R1.sumOfSquares(v2)           y0 = sum(h[i]*h[i])
v4 = R2.gatherSum(v2, index)       y1 = sum(h[index[j]])
outputs = (v3, v4)
```

`R0`, `R1` and `R2` are reusable region kinds, not manually authored derivatives
of this entire program. Their declared input/output identities and dependencies
allow forward scheduling, reverse order and accumulation destinations to be
computed. Two consumers refer to exactly the same `v2`; equal numeric values
must not be substituted for that identity. This representation does not require
committing to a general runtime graph IR or a particular typed-tree encoding.

```text
v0: x --+
        +--> R0: scaled sin --> v2: h --> R1: square/sum --> v3: y0
v1: p --+                         |
                                  +--> R2: gather/sum --> v4: y1
```

Materialize `h` once in this first plan. Inlining R0 into both consumers would
change the work/storage tradeoff and is not the chosen sharing behavior. The
planner can explore that alternative later; this milestone needs an observable
shared-producer baseline.

## Execution record and residual schema

The reference uses the following concrete records:

```text
Inputs      { x, p }
Outputs     { y0, y1 }
OutputSeeds { a, b }
Cotangents  { dx, dp }
Residuals   { x, p, h, routing }
```

Routing validates indices once and retains immutable shape and route data.
Residuals retain that routing alongside saved inputs and h; reverse therefore
cannot receive unrelated current routing. Residual constructors are internal.

| Retained item | Reverse demand |
| --- | --- |
| `savedX` | `cos(p*x)` and the shared-parameter contribution |
| `savedP` | Local coefficient and `dx`, even when `p` is inactive |
| `savedH` | Derivative of square in R1 |
| Plan routing/shapes | R2's scatter-add and workspace sizing |

Owned Array values can retain input/route storage without an immediate element
copy; they still retain the entire backing allocation. Ordinary subsequent caller
mutation must preserve the saved forward snapshot through value semantics.
Borrowed pointers exist only inside synchronous buffer scopes during execution.
Unsafe external mutation is outside this initial safe Array interface.

The reference stores x, p and h directly rather than in node-indexed tables.
No cosine array or local gradient is retained. Those coefficients are recomputed
inside the producer reverse. This is an explicit initial policy rather than a
claim that it minimizes memory.

## Explicit forward target

```text
validate immutable routing once; check input length on each call
retain x and p in the execution record
allocate h[N] and reduction scratch outside the drain bodies

R0 forward:
    for i in 0..<N:
        h[i] = sin(p*x[i])

R1 forward:
    y0 = treeSum(map(h, square), initial: 0)

R2 forward:
    y1 = treeSum(gather(h, index), initial: 0)

return Outputs(y0, y1), Residuals(x, p, h, routing)
```

Map/square and gather fuse into their reduction input streams: they do not
require separate `square[N]` or `gathered[M]` arrays. R0 has already completed
before either consumer reads materialized `h`. R1 and R2 initially execute in
that deterministic order and reuse scratch after the earlier reduction joins.

Use Gangline's fixed adjacent-pair `reduceTree`, not an assumed sequential sum
API. It changes floating-point parenthesization relative to a left fold. Empty
reductions return their initial zero. Numerical validation uses stated tolerances;
bitwise equivalence to a differently grouped reference is not an acceptance rule.

## Explicit reverse target

Start from arbitrary scalar seeds `(a, b)` for `(y0, y1)`. A reverse schedule
traverses consumers before their producer and adds contributions by value identity.
For the chosen consumer order, R2 precedes R1:

```text
validate workspace shapes/association; reset all accumulation state
allocate or reuse dh[N], dx[N], dpTerms[N] and reduction scratch

R2 reverse:
    for j in 0..<M in increasing order:
        dh[index[j]] += b

R1 reverse:
    for i in 0..<N:
        dh[i] += a * (2*h[i])

R0 reverse, only after both dh contributions have arrived:
    for i in 0..<N:
        c = cos(p*x[i])
        dx[i]      = dh[i] * p    * c
        dpTerms[i] = dh[i] * x[i] * c
    dp = treeSum(dpTerms, initial: 0)

return Cotangents(dx, dp)
```

R2 combines sum's broadcast with gather's scatter-add; no `dgathered[M]`
temporary is necessary. Repeated indices must add, not overwrite. Use a
serial additive endpoint/loop constrained to Seq. A replacing `Push` or ordinary
scatter into an Array is not an additive destination. A future concurrent backend
needs its own collision strategy; `Sendable` alone does not make these writes safe.

R1 similarly combines sum's broadcast with the local square pullback. R0's
per-element body computes cosine once and emits both cotangent components; avoid
separately re-evaluating the whole producer for each output root. `dpTerms` is an
explicit initial workspace choice until a measured reduction/fusion change removes
it. The reference writes this complete reverse explicitly to establish expected
output. Deriving it from reusable rules and dependencies remains future work;
per-kernel handwritten VJPs are not the production goal.

## Reuse and proposed inactive-parameter variant

Residuals are immutable and reusable across reverse calls with different seeds.
Each call currently receives fresh accumulation workspace; neither seeds nor
residuals are consumed. Workspace cannot be shared by overlapping calls. Initial
support is synchronous serial execution, without a broader concurrency guarantee.

A future generated variant with only `x` active should keep the same primal
outputs and retain `p`. Omit `dpTerms`,
its reduction and the returned `dp`. The first implementation may still retain
`x` and `h`; general activity inference and residual pruning belong to later work.
Do not decide activity by observing that a current parameter or seed is zero.

## Storage and work baseline

Persistent execution data includes `x[N]`, `h[N]`, `p` and plan routing `[M]`.
Account for retained backing allocations, not merely new allocations. Forward
scratch can reuse the larger of the two reduction scratch requirements.
Reverse uses `dh[N]`, `dx[N]` and, for active `p`, `dpTerms[N]`, plus reduction
scratch. `dx` is returned output storage; other scratch can be released or reused
after reverse. Describe any additional plan metadata and setup closure allocations
rather than hiding them in a zero-allocation claim.

The intended element loops contain no per-element allocation. The
[reference measurements](BENCHMARK-REFERENCE.md) report whole-call allocator
counts; they do not independently prove allocation-free drain bodies. Materialization,
residual retention, zeroing, workspace preparation and reduction launches all count.

The reference tests check analytic VJPs, finite differences, directional pairing,
empty and repeated routes, arbitrary seeds and reuse after caller mutation.
Identity/activity/depth cases must be established for the future generation route;
passing the handwritten numerical reference does not establish those properties.
