# Emitting ordinary Gangline primals

The emitter turns a handwritten network into Swift for the original
computation. This guide follows the shared producer example from its
intermediate representation (IR) to the compiled result.

## Inspect a generated function

Run the corpus from the repository root.

    scripts/check-primal-emission.sh

Open sharedProducer.ssa.txt and Sources/PrimalChecks/sharedProducer.swift inside
.build/emitted-primals. The source fixture constructs a handle for reading the
shared buffer before it writes that buffer. In the IR dump, both reductions read
the version created by the write. In the Swift output, the handle stays where
the fixture constructed it and the reductions run after the write.
[Handwritten network fixtures](../Tests/GanglineIRTests/HandwrittenNetworks.swift)

## API

The package tests call these APIs in sequence.

```text
Program
  -> normalized()
  -> NormalizedProgram
  -> swiftFunction(in: FunctionDeclSyntax)
  -> ordinary Gangline Swift
  -> Swift compiler
```

`NormalizedProgram.swiftFunction(in:)` replaces the supplied function body and
returns Swift source. The declaration supplies external parameter labels, Swift
types, ownership modifiers, attributes, generic parameters/constraints and
async/throws context. Internal parameter names and order must match the IR.
Only Void-returning kernel bodies are supported. Imports, aliases, helper
functions and enclosing lexical context stay in the surrounding source file;
the emitter does not resolve or recreate them. `rethrows` is currently rejected.
Swift checks payload types, shapes encoded in types, generic requirements,
ownership and Sendable constraints when compiling the emitted program.

The emitter uses `SwiftSyntax` to rewrite the **exact reference occurrences** in
Swift fragments. It does not replace text by spelling, interpret scalar code or
look up mangled closure names. Generated identifiers avoid tokens in all emitted
fragments, type annotations and the function declaration, including closure locals
and capture aliases. Missing type annotations stay absent; explicit annotations
are retained. Supplied syntax/reference metadata must already be complete.

Supported network lowering mirrors current upstream: map, zip/contrazip with two
or three operands, gather, scatter, and contramap with zero, one or two auxiliary
Pulls. Unsupported arities fail explicitly. Lazy segmentedReduce remains in the
core vocabulary but is rejected by this emitter until upstream supplies its API.
Endpoint constructors are supplied Swift fragments; no storage adapter or
allocation strategy is inserted into a generated kernel.

## Bindings, effects and control flow

Definitions remain at their normalized construction sites, as immutable Swift
bindings. A previously constructed Pull reads live storage at terminal execution;
no snapshots or per-terminal handle reconstruction are introduced. Unused
initializations are retained, since construction may have observable behavior.
Swift can consequently warn about unused immutable bindings; eliminating them
would require effect analysis.

Conditionals with storage joins alone become ordinary `if` statements. Conditional
**binding** joins use an immediately invoked closure returning the selected arm's
values, or tuple of values. This lets Swift infer types without introducing
mutable variables captured by later @Sendable closures. The closure inherits the
function's async/throws spelling. The predicate occurs once and only the selected
arm runs; structured nested regions use the same lowering recursively. Ordinary
Swift reference/handle copying applies. Logical storage versions and storage joins
emit no allocations, copies or buffer replacements.

Whole-source reductions emit Gangline's reduceAll with an explicit tree or
chunked strategy. The emitter preserves the workspace, backend, execution
context and try or await mode. A drain uses Push.drain and constructs the
destination before the source. See Terminal.drain for the evaluation order.
A frontend capturing a different call spelling must introduce explicit bindings
when needed to preserve effectful operand evaluation order. Other combinators use
ordinary Swift receiver/argument evaluation order. Checks retain their original
position and branch, and a propagated failure prevents later statements.

This is source-order primal emission. It does not schedule kernels, prove fusion,
select residuals, differentiate scalar fragments or transform array-level AD.
There is no runtime AST traversal in the generated numerical executable.

## Compile-and-run evidence

The check builds and runs the generated functions in a standalone package.
That package uses Gangline 0.1.0 by default. GANGLINE_PATH overrides the
dependency for the root and generated packages. Generated headers record the
version or local commit and whether the local checkout has edits.

The corpus writes these files under .build/emitted-primals.

- `Sources/PrimalChecks/<fixture>.swift`: actual emitted function bodies.
- `<fixture>.ssa.txt`: normalized IR used to produce them.
- `Sources/PrimalChecks/Runtime.swift` and `Runner.swift`: test storage adapters and
  independent loop/expected-value controls, copied from
  [EmittedPrimalSupport](../Tests/EmittedPrimalSupport).
- `Package.swift`: standalone compilation boundary.

The deterministic corpus checks shared producer with tree/chunk reductions,
write-thrice with repeated scatter destinations and destination reuse, a source
constructed before conditional overwrite, scalar/Pull/Push binding joins,
explicit captures across reassignment, closure-local/member-name collisions,
partial writes, ordered read-only validation and both branch outcomes. It also
compiles generic async/typed-throws context, executes a multicore terminal with
explicit context, exercises zip/contrazip and all supported contramap arities,
and checks propagated, optional and forced-success body errors plus a separately
fallible backend. Zero/singleton/non-power-of-two lengths and repeated gathers
are included. Numerical comparisons use independent loops and bounded tolerance;
no speed or optimizer-quality claim is made by this check.
