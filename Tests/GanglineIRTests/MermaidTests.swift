// Copyright (c) 2026 The Gangline project authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation
import GanglineIR
import Testing

private func nodeID(in diagram: String, containing text: String) throws -> String {
    let line = try #require(diagram.split(separator: "\n").first { $0.contains("]:::") && $0.contains(text) })
    return try String(#require(line.split(separator: "[").first)).trimmingCharacters(in: .whitespaces)
}

private func terminalRegion(in diagram: String, number: Int) throws -> String {
    let lines = diagram.split(separator: "\n")
    let start = try #require(lines.firstIndex { $0.contains("subgraph") && $0.contains("T\(number):") })
    let end = try #require(lines[(start + 1)...].firstIndex { $0.trimmingCharacters(in: .whitespaces) == "end" })
    return lines[start ... end].joined(separator: "\n")
}

@Test func mermaidShowsMaterializationAndSharedHandlesAcrossTerminalRegions() throws {
    let program = HandwrittenNetworks.sharedProducer()
    try program.validateStructure()
    let diagram = program.mermaidDetailedDiagram
    guard case let .letBinding(.pull(shared, _), _) = program.body else { Issue.record("missing shared handle"); return }
    let source = try nodeID(in: diagram, containing: "h.source")
    let sink = try nodeID(in: diagram, containing: "h.sink")
    let resource = try "s_" + String(#require(program.storage.first { $0.name == "h" }).id.rawValue)
    #expect(diagram.contains("\(resource) -.->|\"read when produced (elements)\"| \(source)"))
    #expect(diagram.contains("\(sink) -.->|\"overwrite (elements)\"| \(resource)"))
    #expect(diagram.contains("\(source) -.->|\"defines\"| b_\(shared.id.rawValue)"))
    #expect(diagram.split(separator: "\n").filter { $0.contains("b_\(shared.id.rawValue) -.->|\"handle\"|") }.count == 2)
    #expect(try terminalRegion(in: diagram, number: 1).contains("sin(p * $0)"))
    #expect(try terminalRegion(in: diagram, number: 2).contains("use Pull %\(shared.id.rawValue)"))
    #expect(try !terminalRegion(in: diagram, number: 2).contains("h.source"))
    #expect(try terminalRegion(in: diagram, number: 3).contains("gather"))
    #expect(diagram.contains("not proven fusion"))
}

@Test func mermaidKeepsWriteThriceOrderAndUnversionedAccumulation() throws {
    let program = HandwrittenNetworks.writeThrice()
    let diagram = program.mermaidDetailedDiagram
    let resource = try "s_" + String(#require(program.storage.first { $0.name == "output" }).id.rawValue)
    let first = try nodeID(in: diagram, containing: "T1 drain")
    let second = try nodeID(in: diagram, containing: "T2 drain")
    let third = try nodeID(in: diagram, containing: "T3 drain")
    #expect(diagram.contains("\(first) ==>|\"next\"| \(second)"))
    #expect(diagram.contains("\(second) ==>|\"next\"| \(third)"))
    #expect(diagram.split(separator: "\n").filter { $0.contains("|\"accumulate (elements)\"| \(resource)") }.count == 2)
    #expect(diagram.split(separator: "\n").filter { $0.contains("\(resource) -.->|\"read old (elements)\"|") }.count == 2)
    #expect(diagram.contains("Storage (unversioned)"))
    #expect(!diagram.contains("output@"))
}

@Test func mermaidPreservesConditionalCheckPlacementAndEmptyBranch() throws {
    let flag = ValueBinding(SymbolID(0), "flag")
    let program = Program(name: "branch", parameters: [.value(flag)], body:
        .conditional(condition: .reference(flag.id), then: .check(code("try validate()"), reads: []), else: .sequence([])))
    let diagram = program.mermaidDetailedDiagram
    let branch = try nodeID(in: diagram, containing: "[\"if\"]")
    let check = try nodeID(in: diagram, containing: "try validate()")
    let empty = try nodeID(in: diagram, containing: "[\"empty\"]")
    let join = try nodeID(in: diagram, containing: "control join (not SSA)")
    #expect(diagram.contains("\(branch) ==>|\"true\"| \(check)"))
    #expect(diagram.contains("\(branch) ==>|\"false\"| \(empty)"))
    #expect(diagram.contains("\(check) ==>|\"continue\"| \(join)"))
    #expect(diagram.contains("\(empty) ==>|\"continue\"| \(join)"))
    #expect(!diagram.contains("\(check) ==>|\"next\"| \(empty)"))
}

@Test func mermaidShowsAssignmentsWithoutChoosingAVersionForHandleUses() throws {
    let handle = PullBinding(SymbolID(0), "source")
    let initial = PullExpression.endpoint(PullEndpoint(code("initialSource"), reads: []))
    let replacement = PullExpression.endpoint(PullEndpoint(code("replacementSource"), reads: []))
    let program = Program(name: "assignment", parameters: [], body:
        .varBinding(.pull(handle, initial), body: .sequence([
            .assign(.pull(handle.id, replacement)),
            .terminal(.drain(source: .reference(handle.id), destination: .endpoint(PushEndpoint(code("discard"), writes: [])), execution: Execution(backend: code("backend")))),
        ])))
    try program.validateStructure()
    let diagram = program.mermaidDetailedDiagram
    let update = try nodeID(in: diagram, containing: "assign %0")
    let use = try nodeID(in: diagram, containing: "use Pull %0")
    let value = try nodeID(in: diagram, containing: "replacementSource")
    #expect(diagram.contains("\(value) -.->|\"new value / handle\"| \(update)"))
    #expect(diagram.contains("\(update) -.->|\"sets\"| b_0"))
    #expect(diagram.contains("b_0 -.->|\"handle\"| \(use)"))
    #expect(!diagram.contains("\(value) -->|\"values\"| \(use)"))
}

@Test func mermaidCaptureOrderIsDeterministicAndIndependentOfSyntaxNodeIdentity() {
    let a = ValueBinding(SymbolID(7), "a"), b = ValueBinding(SymbolID(2), "b")
    let expression = code("a + b + a", captures: ["a": a.id, "b": b.id])
    func program(_ code: SwiftFragment) -> Program {
        Program(name: "captures", parameters: [.value(a), .value(b)], body: .check(code, reads: []))
    }
    let reversed = SwiftFragment(expression.syntax, references: expression.references.reversed())
    let reparsed = code("a + b + a", captures: ["a": a.id, "b": b.id])
    #expect(program(expression).mermaidDetailedDiagram == program(reversed).mermaidDetailedDiagram)
    #expect(program(expression).mermaidDetailedDiagram == program(reparsed).mermaidDetailedDiagram)
    #expect(program(expression).mermaidDetailedDiagram.split(separator: "\n").filter { $0.contains("b_7 -.->|\"capture\"|") }.count == 1)
}

private func escapingProgram() -> Program {
    let buffer = ValueBinding(SymbolID(Int.min), "quoted \" | <b> & #34;\nnext")
    return Program(name: "quote \" | <b> & #34;\nnext", parameters: [.value(buffer)], storage: [StorageResource(StorageID(-1), "unsafe \" label")], body:
        .check(code("try validate(buffer)", captures: ["buffer": buffer.id]), reads: [StorageRegion(StorageID(-1))]))
}

@Test func mermaidEscapesLabelsAndSupportsNegativeIdentities() throws {
    let program = escapingProgram()
    try program.validateStructure()
    let diagram = program.mermaidDetailedDiagram
    for escaped in ["#34;", "#124;", "#60;b#62;", "#38;", "#35;34;"] {
        #expect(diagram.contains(escaped))
    }
    #expect(!diagram.contains("<b>"))
    #expect(diagram.contains("b_m9223372036854775808"))
    #expect(diagram.contains("s_m1"))
    #expect(!diagram.contains("#34;\nnext"))
}

private func consumerProgram() -> Program {
    let source = PullExpression.endpoint(PullEndpoint(code("iota"), reads: []))
    let discard = PushExpression.endpoint(PushEndpoint(code("discard"), writes: []))
    let sink = PushExpression.contramap(destination:
        .scatter(destination: .contrazip([discard, discard]), shape: code("shape"), index: code("route")),
        auxiliary: [source], transform: code("{ pair, value in (pair.0 + value, pair.1) }"))
    let reduction = Reduction(source: .zip([source, source]), initial: code("0"), combining: code("combine"), output: sink,
                              scratch: Workspace(code("scratch"), regions: [StorageRegion(StorageID(0))]),
                              execution: Execution(backend: code("backend"), context: code("context"), awaits: true, tryKind: .propagate))
    return Program(name: "consumerComposition", parameters: [], storage: [StorageResource(StorageID(0), "workspace")], body:
        .terminal(.reduceChunks(reduction, chunkCount: code("chunks"))))
}

@Test func mermaidShowsConsumerDirectionCollectiveWorkspaceAndInvocation() throws {
    let program = consumerProgram()
    try program.validateStructure()
    let diagram = program.mermaidDetailedDiagram
    let contramap = try nodeID(in: diagram, containing: "contramap")
    let scatter = try nodeID(in: diagram, containing: "scatter")
    let fanout = try nodeID(in: diagram, containing: "contrazip")
    let collective = try nodeID(in: diagram, containing: "T1 reduceChunks")
    #expect(diagram.contains("\(collective) -->|\"result\"| \(contramap)"))
    #expect(diagram.contains("\(contramap) -->|\"values\"| \(scatter)"))
    #expect(diagram.contains("\(scatter) -->|\"routed values\"| \(fanout)"))
    #expect(diagram.contains("\(collective) -.->|\"clobber workspace (unknown view)\"| s_0"))
    #expect(diagram.contains("try=propagate, await=true"))
    #expect(diagram.contains("chunks: chunks"))
}

@Test func mermaidShortensSwiftLabelsAndHandlesEmptyPrograms() throws {
    let long = String(repeating: "x", count: 200)
    let program = Program(name: "long", parameters: [], body: .check(code(long), reads: []))
    #expect(program.mermaidDetailedDiagram.contains("…"))
    #expect(!program.mermaidDetailedDiagram.contains(long))
    let empty = Program(name: "empty", parameters: [], body: .sequence([])).mermaidDetailedDiagram
    let entry = try nodeID(in: empty, containing: "[\"entry\"]")
    let done = try nodeID(in: empty, containing: "[\"done\"]")
    #expect(empty.contains("\(entry) ==>|\"next\"| \(done)"))
}

@Test func mermaidSuppressesOnlyRedundantStorageConstructionCaptures() throws {
    let buffer = ValueBinding(SymbolID(0), "buffer")
    let id = StorageID(0)
    let source = PullExpression.endpoint(PullEndpoint(code("buffer.source", captures: ["buffer": buffer.id]), reads: [StorageRegion(id)]))
    let program = Program(name: "captures", parameters: [.value(buffer)], storage: [StorageResource(id, "buffer", provenance: .borrowed(buffer.id))], body:
        .terminal(.drain(source: .map(source: source, transform: code("{ $0 + buffer.count }", captures: ["buffer": buffer.id])),
                         destination: .endpoint(PushEndpoint(code("discard"), writes: [])), execution: Execution(backend: code("backend")))))
    try program.validateStructure()
    let diagram = program.mermaidDetailedDiagram
    let map = try nodeID(in: diagram, containing: "buffer.count")
    #expect(diagram.contains("b_0 -.->|\"capture\"| \(map)"))
    #expect(diagram.contains("%0 buffer<br/>value parameter"))
    #expect(!diagram.contains("construction capture"))
}

private func mutableBindingsProgram() -> Program {
    let seed = ValueBinding(SymbolID(0), "seed")
    let input = PullBinding(SymbolID(1), "input")
    let output = PushBinding(SymbolID(2), "output")
    let scalar = ValueBinding(SymbolID(3), "scalar")
    let sink = PushBinding(SymbolID(4), "sink")
    return Program(name: "mutableBindings", parameters: [.value(seed), .pull(input), .push(output)], body:
        .varBinding(.value(scalar, .reference(seed.id)), body:
            .varBinding(.push(sink, .reference(output.id)), body: .sequence([
                .assign(.value(scalar.id, .swift(code("1")))),
                .assign(.push(sink.id, .reference(output.id))),
                .terminal(.drain(source: .reference(input.id), destination: .reference(sink.id), execution: Execution(backend: code("backend")))),
            ]))))
}

@Test func mermaidRetainsValueAndConsumerBindingsAndAssignments() throws {
    let program = mutableBindingsProgram()
    try program.validateStructure()
    let diagram = program.mermaidDetailedDiagram
    for label in ["var %3 scalar", "var %4 sink", "assign %3", "assign %4", "use Push %4", "Pull parameter", "Push parameter"] {
        #expect(diagram.contains(label))
    }
}

/// Optional fixture export for local rendering, never part of numerical execution.
@Test func mermaidInspectionFixtures() throws {
    let programs: [(String, Program)] = [
        ("shared-producer", HandwrittenNetworks.sharedProducer()),
        ("write-thrice", HandwrittenNetworks.writeThrice()),
        ("conditional-overwrite", HandwrittenNetworks.conditionalOverwrite()),
        ("segmented-producer", HandwrittenNetworks.segmentedProducer()),
        ("routed-overwrite", HandwrittenNetworks.routedOverwrite()),
        ("component-overwrite", HandwrittenNetworks.componentOverwrite()),
        ("consumer-composition", consumerProgram()),
        ("mutable-bindings", mutableBindingsProgram()),
        ("escaping", escapingProgram()),
    ]
    let directory = ProcessInfo.processInfo.environment["GANGLINE_IR_DIAGRAM_DIRECTORY"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    if let directory {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    for (name, program) in programs {
        try program.validateStructure()
        let diagram = program.mermaidDiagram
        #expect(diagram.hasPrefix("flowchart TB\n"))
        if let directory {
            try diagram.write(to: directory.appendingPathComponent(name + ".mmd"), atomically: true, encoding: .utf8)
            try program.mermaidDetailedDiagram.write(to: directory.appendingPathComponent(name + "-detailed.mmd"), atomically: true, encoding: .utf8)
            try program.prettyPrinted.write(to: directory.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        }
    }
}

@Test func compactMermaidCollapsesAliasesAndOmitsBookkeeping() throws {
    let program = HandwrittenNetworks.sharedProducer()
    let compact = program.mermaidDiagram
    let detailed = program.mermaidDetailedDiagram
    #expect(!compact.contains("use Pull"))
    #expect(!compact.contains("borrowed %"))
    #expect(!compact.contains("backend:"))
    #expect(!compact.contains("entry"))
    #expect(compact.contains("sin(p * $0)"))
    #expect(compact.contains("gather"))
    #expect(compact.contains("T1 drain"))
    #expect(compact.contains("T2 reduceTree"))
    #expect(compact.contains("T3 reduceTree"))
    let h = try nodeID(in: compact, containing: "[\"h\"]")
    #expect(compact.split(separator: "\n").filter { $0.contains("\(h) -->") }.count == 2)
    #expect(compact.count < detailed.count / 2)
}
