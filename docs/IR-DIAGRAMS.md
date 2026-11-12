# Inspect the source IR as a diagram

**Audience:** Contributors inspecting capture and transformation inputs.
**Purpose:** Export a source-network view and render it in a browser, report or
Ghostty/Kitty terminal.

## Export

The core provides text and two diagram views:

```swift
print(program.prettyPrinted)    // Complete constructor-style text
print(program.mermaidDiagram)   // Compact network overview
print(program.mermaidDetailedDiagram) // Captures, handles and access contracts
```

The text printer lives in Sources/GanglineIR/Pretty/Text.swift; the diagram
printer lives in [Pretty/Mermaid.swift](../Sources/GanglineIR/Pretty/Mermaid.swift).
The API comments own their contracts; the [core note](CORE-IR.md) owns the IR.

To inspect the existing handwritten fixtures without a new executable target:

```sh
scripts/export-ir-diagrams.sh
```

## Read the diagram

The default is an overview: storage nodes connect directly to combinators and
terminals. Immutable Pull/Push aliases are collapsed; scalar captures, workspace,
backend settings, terminal-to-terminal execution-order edges, entry/exit markers and endpoint construction syntax are omitted.
Single-region read endpoints and simple write endpoints collapse to their storage
node, hiding view and initialization/overwrite details. Accumulating or more
complex endpoints retain their access edges. Mutable handles remain explicit and
unresolved. This is a selective array-network view, not a complete dependency graph.
A scalar parameter such as `p` remains visible in a map label rather than getting
its own node and arrow. Use the detailed diagram or text to inspect full contracts.

Solid arrows show pipelines; thick arrows retain other statement/control ordering.
Terminal numbers retain source traversal order; the compact view omits direct order
edges between terminals so independent branches can sit side by side. This does
not indicate that they execute concurrently. Terminal
boxes show inline combinators, not proven fusion. For shared producer, the main
shape is `x → map → drain → h`, then two branches from `h`, each ending in a
reduction and output. Shared immutable combinator definitions stay shared in the
drawing; this does not promise caching or execution only once.

The detailed view additionally uses these conventions:

- **Solid arrows:** producer pipelines and consumer routing. Consumer chains run
  from a terminal through scatter/contramap/contrazip toward their endpoints.
- **Dotted labelled arrows:** binding definitions/handle uses, scalar captures and
  declared storage access. These have different meanings, stated on each edge.
  Accumulation includes its implicit read of the old destination. Workspace
  accesses are attached to their executing collective.
- **Thick arrows:** source execution order and true/false branch paths. A check
  remains on its branch, before the next statement. The conditional's control
  join records continuation, not an SSA value/storage merge.
- **Terminal boxes:** the expression trees written inline at each drain or
  collective. A shared let-bound descriptor is drawn once outside those boxes,
  with handle-use nodes inside its consumers. This does not materialize its values
  or prevent the compiler from inlining its pipeline into several consumers.

Parameters appear when referenced by the displayed graph. Constructor/workspace
captures of handles already identified by their declared storage access are
suppressed; other scalar uses of the same handle still appear. Resource names and
provenance remain visible. The text dump retains the full constructor syntax.

Terminal numbering follows the source traversal, including both conditional
branches. Anonymous operation IDs follow traversal; they are not persistent
cross-pass identities. A box is not a measured fused kernel or a promise of one backend launch;
a collective may launch several passes. Scalar/routing snippets are abbreviated;
use the text dump for full syntax and contracts.

Storage nodes have logical resource IDs and remain unversioned. A write followed
by a later read can form a visual cycle through that resource; this is not an
inferred loop. Likewise, mutable-handle definitions and assignments remain visible
without resolving which version reaches a use. The diagram does not discover
hidden effects, infer alias relationships or manufacture SSA dependencies.

## Render and display

With Mermaid CLI (`mmdc`) available:

```sh
mmdc -i .build/ir-diagrams/shared-producer.mmd \
  -o .build/ir-diagrams/shared-producer.png -t dark -b transparent -s 2
kitten icat --stdin=no --transfer-mode=stream \
  .build/ir-diagrams/shared-producer.png
```

The same Mermaid source can be rendered as SVG by selecting an `.svg` output.
Rendering/image display are external tools, not dependencies of GanglineIR.
See [Mermaid CLI](https://github.com/mermaid-js/mermaid-cli) and
[kitten icat](https://sw.kovidgoyal.net/kitty/kittens/icat/) for installation and
options. Ghostty supports the
[Kitty graphics protocol](https://ghostty.org/docs/features).

Later capture/generation tasks can write the same format to stage-specific files.
The current source printer establishes the visual vocabulary; normalized SSA and
reverse graphs need printers for those representations once they exist.
