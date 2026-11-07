# Write-thrice fixture: mutation and accumulation

**Audience:** Contributors implementing capture and differentiation.
**Status:** Handwritten upstream Swift references and their correctness tests are
implemented. Capture and automatic differentiation of this fixture remain future
work; there are no performance measurements for it yet.

[WriteThrice.swift](../Benchmarks/Reference/WriteThrice.swift) contains the integer
primal and the floating-point primal/forward/residual/reverse target, importing
only upstream Gangline and GanglineSequential. The
[independent controls](../Tests/UpstreamSplitReferenceTests/WriteThriceTests.swift)
validate these handwritten programs, not an automatic transformation.

## Original program

An independent loop oracle is:

```text
arr = [0, 1, ..., N-1]
for j in 0..<10:
    arr[(j*j) % N] += 1
for i in 0..<N:
    arr[i] += 1
return arr
```

The desired reified graph is:

```text
iota(N) ---------------- overwrite --> arr@1
                                         |
ten routed unit contributions ---- add --> arr@2
                                         |
ones(N) -------------------------- add --> arr@3
```

Both additions read the previous destination version. Repeated histogram
destinations accumulate sequentially. The initial allocation contents are killed
by the full overwrite; initialization need not become a mathematical input.
Logical versions do not require three physical arrays or a copy after each drain.

The upstream Swift source reference implements sequential accumulation with an
additive raw Push. Its effects must be supplied explicitly to the capture layer;
silently inspecting an arbitrary consumer closure is not an option. Whether to expose a named accumulation endpoint and internal scatter
in upstream Gangline is separate from the required graph semantics.

## Differentiable companion and expected split

The integer original tests capture and effects, not numerical AD. The
floating-point companion has active inputs `x[N]`, contributions `w[M]` and
increments `u[N]`, plus fixed inactive routing `route[M]`:

```text
arr[:] = x[:]
for j in 0..<M:
    arr[route[j]] += w[j]
for i in 0..<N:
    arr[i] += u[i]
return arr
```

The executable handwritten target follows this mathematical split. Its explicit
augmented forward returns the final array and an owned record
of routing/shapes associated with that execution. No old array values are needed
by these linear local rules. A seeded reverse has the mathematical result:

```text
reverse(residuals, seed[N]):
    du[i] = seed[i]
    dw[j] = seed[route[j]]
    dx[i] = seed[i]
```

Separate returned cotangent buffers may be used initially. The overwritten initial
contents of the destination receive no cotangent. Reverse propagation through
addition preserves the destination cotangent for the preceding version; it must
not clear it as though addition were an overwrite. This tests mutation rules even
though their composition simplifies to the formulas above.

The handwritten references pass independent loop comparisons, repeated routes,
empty inputs/contributions, arbitrary seeds, finite differences for every active
input, caller mutation, reused destination storage and repeated reverse calls.
The additive sink's Pull is constructed before the overwrite; its later reads
observe the updated contents. Invalid shapes/routes are rejected before drains.
Run these checks with `scripts/test-linux.sh --filter writeThrice`.

Generated primal and split must eventually pass the same controls. Capture must
also explicitly assert version bindings for a Pull constructed before an
intervening write; numerical reference tests alone do not establish graph identity.
Neither this simple linear companion nor the literal original establishes that
nonlinear overwrites retain sufficient residuals; add that case as mutation AD grows.
