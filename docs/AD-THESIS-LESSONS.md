# Lessons from Smeding's thesis for Gangline differentiation

Tom Smeding's thesis connects simple, compositional descriptions of reverse AD
to the work required for efficient array implementations. The most useful lesson
for Gangline is to preserve array structure while making sharing, accumulation
and retained primal information explicit. Fast CHAD supplies particularly useful
implementation techniques; dual-numbers reverse AD explains why naive sharing
and scalar recording can become expensive.

## The thesis's progression

The source is Tom Smeding's 2026 thesis,
[Reverse-mode Automatic Differentiation for Functional Array Languages](https://tomsmeding.com/f/thesis-2026-09-02-digital-cover.pdf).
Section and page references below use its printed numbering, not PDF page indices.

```text
Dual-numbers reverse AD (Chapter 3)
    +--> Factor shared work; mutable adjoints; fork/join structure
    +--> Bulk array transformation and symbolic reverse (Chapter 4)

CHAD (Chapter 5)
    +--> Efficient CHAD: repair asymptotic costs (Chapter 6)
    +--> Fast CHAD: improve generated code and storage (Chapter 7)
```

Dual-numbers reverse AD primarily enriches scalar leaves with backpropagation
information. CHAD explicitly transforms the primal and cotangent behavior of each
language construct. This makes adding constructs more deliberate, but allows
efficient structural derivatives to be installed directly. Neither associated
transpose types nor a `backpropagate` method alone makes a Swift implementation
CHAD; those are representation choices within a broader differentiation design.

Efficient CHAD addresses complexity through sparse representations, state passing,
mutable accumulation and an amortized argument. Only the sequential first-order
fragment is formally proved (Agda; p. 232). The array extension is argued
informally (section 6.6, p. 260), and the closure-conversion fix for function
types is argued but not formalised (section 6.8). There is no parallel-span
criterion: work stays proportional, but a constant-factor span bound is
impossible (section 6.7, p. 264). Fast CHAD improves execution but introduces
compromises, including dense-zero initialization that makes optimal complexity
false rather than merely unproved (section 7.2.2; p. 351). Its prototype emits
sequential C without loop fusion and does not demonstrate state-of-the-art array
performance (p. 332). See Chapters 6-8, especially sections 7.2.2, 7.5 and 8.3.

Fast CHAD's favourable fragment is *Idealised Accelerate* (section 7.1, Fig. 7.1,
pp. 303-305): flat arrays, a strict separation of array programs from element
expressions, and the restriction, "copied from Accelerate", that element code
refers to an enclosing array only by indexing an array *variable* or querying its
length. That restriction is what makes the reverse of indexing an O(1)
accumulation (p. 310). The thesis's practical target is therefore close in shape
to Gangline's Pull element functions; the consequences for fused producers are
discussed under [arrays](#differentiate-arrays-at-their-existing-structural-boundary).

## Preserve shared work without forcing every expression into storage

Chapter 3, especially section 3.4 (p. 72), repairs repeated backpropagator calls
using linear factoring. At fixed primal inputs, a pullback P is linear:

```text
P(a) + P(b) = P(a + b)
```

A naive recursive reverse can revisit the same producer through every consumer,
unfolding a shared graph into a tree. Accumulating all incoming cotangents before
reversing the producer avoids that duplication. Node identities, delayed reverse
execution and mutable adjoints give an implementation resembling a tape. Merging
only yields at-most-once reversal if contributions are resolved in reverse
dependency order; Chapter 3's monotone identifiers provide identity, a linear
order and a topological order at once (pp. 54-55). Gangline's static networks can
use a static reverse topological schedule instead.

Chapter 3 applies this factoring at runtime because compile-time factoring only
works for straightforward control and data flow (pp. 114-115). Gangline sits in
the compile-time regime; data-dependent control flow or routing needs bulk rules
such as scatter-add, or a runtime mechanism. The parallel extension retains
fork/join structure rather than requiring one globally sequential trace, but it
is task parallelism only; data-parallel array derivatives are explicitly
orthogonal (p. 116). Forks in the primal become joins in the reverse, and shared
cotangent collectors then need atomics (pp. 57, 106). The chapter's parallel
benchmark was limited by forward-pass allocation saturating memory bandwidth
(p. 111), a warning about residual write traffic.

For Gangline, distinguish a source tree within a fused drain from a graph of
shared producers and drains. Shared inputs must receive all contributions; an
expensive shared producer should not silently be reevaluated once per consumer
at every depth. Unfolding cheap expressions can still improve fusion, so reversing
every producer exactly once is not a universal execution requirement. Make the
tradeoff measurable: repeated computation versus a materialized value, residual
or accumulated intermediate cotangent.

Logical value identity is essential. Equal Swift types do not identify the same
input, and equal values do not authorize merging independent roots. Conversely,
alias bindings for one immutable value may share an accumulator. Mutable storage
requires value versions: the same address before and after overwrite can denote
different primal values and different cotangents.

## Differentiate arrays at their existing structural boundary

Chapter 4 shows why arrays of reverse scalars, and even naive reverse arrays,
can generate excessive derivative structure. The bulk-operation transformation
turns indexed element computations into bulk operations before differentiating
them. Many scalar reads become a gather, whose derivative is a scatter-add.
This improves array behavior, but the thesis calls it "unfusion", the exact
opposite of fusion (p. 185); some rules can also increase memory under sequential
execution (p. 153). It requires static shapes, strict conditionals with total
indexing, and no general fold (section 4.4.2). See sections 4.3-4.6 and the
comparison in section 8.2.

Gangline already expresses useful array structure. Preserve gather, map,
broadcast, segmented operations and stage dependencies through differentiation.
Differentiating scalar code inside an element function is a departure from
Chapter 4, which eliminates element lambdas before differentiation (section 4.3.6).
It instead matches Fast CHAD's `build` rule, which differentiates the body per
element and saves its bindings in a per-element tape array (Fig. 7.6). Either way,
avoid recording each array access as an independent scalar operation and then
reconstructing its bulk meaning. Likewise, do not assume a general fold or
recurrence is covered by a specialized sum rule. Task-parallel tape recording and
data-parallel gather accumulation are separate problems with different
synchronization and memory costs.

### Reads become accumulations

The thesis states the read/write duality directly. "If the source language is
allowed to read from a subobject in constant time, then the target language must
be able to write to, or at least add to, such a subobject in constant time"
(p. 306). `build` is "the quintessential gathering … operation, and reverse
differentiation dualises data flow" (p. 263); random reads become random
accumulations (p. 349). Gather and scatter transpose to each other in the
symbolic reverse (section 4.2.2, Fig. 4.20), and index functions are discrete and
never differentiated (section 4.5.3); integers carry no cotangent by type
(p. 208), so routing is inactive without an analysis.

For Gangline this duality is the Pull/Push polarity. What Gangline adds is a
first-class, composable write side. Fast CHAD must add `accum` and `onehot` to its
target language and fuse chains of accumulator projections by post-AD rewriting
(section 7.2.1, Fig. 7.2). Composing index remaps on a `Push` builds the same
projection by construction, with the collision policy kept separate. Additive
scatter transposes to a gather. Overwriting scatter is also linear in its target
and values when routing and the last-writer policy are fixed, but has a different
transpose: only surviving writes receive cotangents, and overwritten target slots
are cleared. Save winner information when it cannot be reconstructed from the
routing and execution order; overwriting alone does not require primal residuals.

### Where the reverse must materialize

Fast CHAD's implementation falls back to constructing a full one-hot cotangent
when indexing is not reducible to a projection of a variable reference (p. 313).
This exposes a possible cost when reading a fused producer, not a general rule
that every non-identity read needs a materialized intermediate cotangent.

For example, a permutation of an elementwise producer can reverse directly into
the input destination: for `y[j] = sin(x[p[j]])` with bijective `p`, write
`dx[p[j]] = dy[j] * cos(x[p[j]])`. No separate cotangent array for the sine
producer is necessary. Repeated reads, multiple consumers and expensive producer
reversal can instead favour an intermediate accumulator, so contributions are
combined before reversing the producer once. The generator must choose primal
and reverse materialization boundaries using sharing, collision and work/storage
requirements. Chapter 4 leaves open whether fusion opportunities survive
differentiation (section 4.8, p. 185).

### Captured values and routing

Naive CHAD of closures differentiates bodies separately for arguments and captured
context, compounding into exponential cost; section 6.8 closes functions so
captures carry no cotangent. Gangline element closures capture active values,
such as `p` in the probe below or constants captured by the v2 macros. Treat
captured active values as explicit inputs before differentiating. The reverse of
broadcasting such a value is a reduction with span at least logarithmic (p. 264).

## Treat cotangent representation as part of the algorithm

Efficient CHAD identifies hidden costs in zero construction, one-hot values,
structured addition and merging environments of variable cotangents. A derivative
can have correct equations and still repeatedly create or traverse large objects.
Fast CHAD then changes the representation to improve practical execution.

| Thesis mechanism | Gangline application | Evidence to seek |
| --- | --- | --- |
| Subobject accumulation, section 7.2.1 | Add directly to an array element or struct field instead of constructing a one-hot object | Direct indexed cotangent writes; no full-array temporary per scalar read |
| Selective accumulation, section 7.5.1.1 | Keep local cotangents in registers; use memory accumulation where sharing or routing needs it | Compare stores, zeroing and vectorization as well as allocation count |
| Static/dynamic sparsity, section 7.5.1.2 | Remove structurally inactive cotangents; avoid dynamic wrappers when presence is known statically | An inactive argument removes its gradient work and exclusive residual dependencies |
| Accumulator reuse, section 7.5.1.4 | Reuse one destination for proven aliases of the same logical value | Avoid redundant zero buffers and whole-array gradient merges |

Fast CHAD applies static sparsity only to merge-style cotangents. Accumulators are
always initialised with dense zeros; reducing their number relies on accumulator
reuse (p. 335). One-hot and expensive zero/plus costs already appear in Chapter 3
and are addressed there with a Cayley transform and sparse maps (pp. 81-83).

Selective accumulation is a polarity choice in Gangline terms. Cotangents in the
merge environment are returned by value, can stay in registers and remain visible
to the compiler, much like a Pull. Cotangents in the accumulation environment are
written to memory, like a Push. Free array variables of a combinator must be in the
accumulation environment so indexing keeps an efficient derivative (p. 333). The
thesis chooses heuristically and has no proof that its choices preserve complexity
(p. 340). Gangline could make this choice explicitly per logical value.

A structurally absent cotangent is different from an array whose entries happen
to be zero at runtime. Activity must follow the requested derivative, not tests
of current numerical values. Similarly, blindly skipping a runtime-zero seed can
change exceptional-value behavior and needs an explicit numerical policy.

Dense accumulators make indexed reverse execution straightforward, but their
initialization can dominate. In section 7.2.2 (p. 313), repeatedly binding an array
can cause repeated dense-zero allocations even when the primal bindings are
cheap. Identity analysis avoids some redundant accumulators, without solving all
cases. For Gangline, report initialization bytes and passes separately from
allocation events; reusing an allocation does not eliminate zeroing or merging.

Accumulation is commutative and associative in the mathematical model. Floating
point addition is not associative, so parallel regrouping still needs numerical
and reproducibility policies. The algebra does not choose between atomics,
private buffers, segmented reductions or owner-based execution for us.

## Generate explicit passes and only the residuals they demand

Fast CHAD's split transformation extracts forward bindings, the primal result
and reverse code by construction. Backpropagator closures then need not survive
into the generated program. This matters especially through arrays and dynamic
control flow, where ordinary compiler inlining is less reliable. See section 7.3
(pp. 314-322).

```text
Structured primal program
    |
    +--> forward bindings + primal result
    |
    +--> explicit reverse code
                   |
                   +--> dependencies on forward information
                                  |
                                  v
                      residual / recomputation plan
```

This supports explicit forward/reverse Gangline entry points with a thin Swift AD
adapter. It does not require banning Swift closures: a composed closure can be an
effective representation if specialization removes its runtime overhead. Compare
actual code generation, particularly across a client-module boundary, rather than
assuming either closure elimination or a type-level encoding guarantees fusion.

Making the split explicit also makes primal storage explicit, which can be worse
than closure capture if done naively (section 7.4). Section 7.4.2 adds a save list
so control-flow and combinator sites store only bindings their reverse uses;
array indexing stores a length rather than the whole array. The reverse never needs
the primal environment itself, except when checkpointing reintroduces forward work
(p. 327). Per-element tapes for `build` and per-node bindings for `fold` are the
residual schema in this formulation (pp. 320-321); a sequential loop's tape is an
array or list (p. 320, footnote 18).

Several residual choices remain open in the thesis itself:

- **Consumer or producer storage.** CHAD stores operation arguments at consumers;
  tapes usually log results at producers. Storing `x` once per multiplication
  duplicates it, while producer-side logging needs a to-be-recorded analysis to
  avoid unused stores (p. 340). Our reference stores at the producer: shared `h`
  is materialized once.
- **Primals or coefficients.** Chapter 3's tape already stores differentiated
  operations (p. 97); local partials such as `cos(p*x)` are a first-class
  residual alternative to primal values.
- **Reduction schedule.** Fold residuals record the primal reduction tree and
  replay it; implementations should specialise them to the actual schedule,
  storing block aggregates on GPUs (pp. 265, 310). Gangline's explicit tree and
  chunk groupings give that schedule directly.

Store pruning (section 7.5.1.3) removes unused primal bindings, including product
components, but dynamic control flow defeats the post-AD liveness analysis; the
thesis would rather integrate it into AD while keeping the transformation total
(p. 341). Gangline should derive residual demand from the simplified reverse:
prune inactive paths, determine which primal values or coefficients remain needed,
then choose retained storage or replay. Retained inputs, outputs and shared
residuals may satisfy several demands without separate copies; their full backing
allocation and lifetime still count toward memory use.

The simple lexical `recompute` rule in section 7.5.1.5 demonstrates how much can
be gained without a globally optimal checkpoint schedule. It also exposes hazards:
recomputed regions can retain duplicate free variables, consumers may still store
a region's result, and lexical boundaries limit scheduling choices. In Gangline,
compare input retention, local coefficients and region replay on the same program.
Require replay to recover the correct primal value version, routing and realized
control decisions. Stateful recurrence checkpoints need a broader lifetime plan
than a single element's recomputation.

## Generation and frontend models

Chapter 4 offers two models for emitting concrete code rather than interpreting a
tape. After simplification, its derivative always has the form "primal lets plus
a symbolic Delta" (section 4.6, proved in section 4.6.6); evaluating that Delta
symbolically, with global sharing converted to let-bindings (section 4.6.4),
produces a gradient program without a runtime interpreter. Its supported fragment
excludes dynamic loops and lazy branches (section 4.8). Section 4.9 also describes
the three-step alternative used by Dex and others: forward-differentiate, unzip
primal from tangent, then transpose only the linear part. Transposing Gangline's
linear routing swaps Pull and Push, so this route deserves comparison with the
Fast CHAD split.

Section 4.10.2 argues for a deep embedding with staging over a preprocessor or
compiler plugin, mainly on maintenance grounds; host-language metaprogramming
provides static control flow such as unrolling and model assembly. The stated
cost is lost sharing. The thesis cites observable-sharing recovery
[Gill 2009; McDonell et al. 2013] as non-trivial to implement and chooses
explicit sharing instead (p. 189). This bears directly on the symbolic
declaration, macro and compiler routes in the
[generation design](AUTOMATIC-GENERATION-DESIGN.md#frontend-alternatives).

## Fusion, lifetimes and parallelism are open

The interaction of fusion with differentiation is an open question in the thesis:
section 4.8 asks for "a better understanding of the interaction between
vectorisation, differentiation and fusion" (p. 185), and the Fast CHAD prototype
performs no fusion (p. 332). Section 7.6 nevertheless treats an array fusion pass
as a straightforward application of existing work (p. 339). For Gangline the
contribution is not fusion itself but what survives into the reverse pass: reverse
materialization, recomputation through Pull versus stored residuals, and fused
reverse drains. A Pull recomputes on each access, so materialization is a
save/recompute decision; the thesis contrasts Futhark's acceptance of some
recomputation with Efficient CHAD avoiding all of it (p. 270).

Parallel complexity remains unproved. Kaler et al. [2021] propose a span target;
the thesis suspects a more precise bound is possible (p. 350). For parallel
scatter-add and shared-input accumulation, follow up Hückelheim and Hascoët [2022]
on differentiating shared-memory parallel loops while preserving parallelism.

## A small probe that exercises the lessons together

Use two outputs, a shared nonlinear producer, a shared active parameter and
repeated inactive gather indices:

```text
h[i] = sin(p * x[i])
y0   = sum(h[i] * h[i])
y1   = sum(h[index[j]])

                        +--> square --> sum --> y0
x, shared p --> sin --> h
                        +--> gather --> sum --> y1
                             repeated indices
```

Let `(a, b)` be arbitrary cotangents for `(y0, y1)`, and let `c[i]` count how often
index `i` occurs in the gather. An analytic oracle is:

```text
dh[i] = 2 * a * h[i] + b * c[i]
dx[i] = dh[i] * p    * cos(p * x[i])
dp    = sum(dh[i] * x[i] * cos(p * x[i]))
```

This checks that both uses reach the same producer, gather collisions accumulate,
and the parameter receives contributions from all elements. Cases with absent
indices, repeated indices, empty gathers and non-unit seeds reveal different
failure modes. Differentiate only with respect to `x` in a second variant: the
`dp` path should disappear, while `p` remains necessary primal information.

Use finite differences and JVP/VJP pairing alongside the analytic formula.
A matching JVP and VJP can share a bug, so the pairing check alone is insufficient.
Inspect reverse work as fan-out and producer depth increase; distinguish deliberate
cheap recomputation from accidental repeated expensive work. Compare explicit
sharing against a fused expansion, retained inputs against coefficients/replay,
and separate-client-module builds against same-module builds.

Record primal and augmented forward, reverse construction and execution,
end-to-end cost, allocations, zeroing/copy/merge bytes, residual and cotangent peak
storage, compile time and code size. An allocation-free drain is necessary for
our intended boundary, but does not establish efficient total differentiation.

## Reading route and limits

Start with section 8.2 (pp. 347-349) for the conceptual comparison, section 3.4
(p. 72) for linear factoring, and sections 7.2-7.5 (pp. 305-338) for implementation
mechanisms. Section 7.1 (pp. 303-305) defines the Accelerate-shaped favourable
fragment; section 7.6 (pp. 339-343) and section 4.8 list the open problems closest
to Gangline. Section 4.10.2 discusses staging and sharing. Sections 8.1 and 8.3
explain the remaining tradeoffs and proof limits.
The related papers are [Parallel dual-numbers reverse AD](https://doi.org/10.1017/S0956796825100051)
and [Efficient CHAD](https://arxiv.org/abs/2307.05738).

These ideas justify specific experiments, not an architectural commitment to a
complete CHAD implementation. They also do not establish arbitrary mutation,
async differentiation, higher derivatives or efficient GPU execution. In
particular, imperative heap mutation needs additional treatment; Tom explicitly
discusses that limitation in section 8.3. Our ownership, primal-versioning,
backend and numerical contracts remain obligations of the Gangline design.
