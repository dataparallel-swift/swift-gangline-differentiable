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

private func nodeID(_ diagram: String, containing text: String) throws -> String {
    let line = try #require(diagram.split(separator: "\n").first { $0.contains("]:::") && $0.contains(text) })
    return try String(#require(line.split(separator: "[").first)).trimmingCharacters(in: .whitespaces)
}

@Test(arguments: [false, true]) func SSAMermaidWriteThriceShowsKillsAndSuccessiveAccumulation(detailed: Bool) throws {
    let program = try HandwrittenNetworks.writeThrice().normalized()
    let diagram = detailed ? program.mermaidDetailedDiagram : program.mermaidDiagram
    let first = try nodeID(diagram, containing: "T1 drain")
    let second = try nodeID(diagram, containing: "T2 drain")
    let third = try nodeID(diagram, containing: "T3 drain")
    #expect(diagram.contains("\(first) -->|\"overwrite (kills old contents)"))
    #expect(diagram.contains("| s_3_v1"))
    #expect(diagram.contains("s_3_v1 -->|\"accumulation"))
    #expect(diagram.contains("\(second) -->|\"accumulate"))
    #expect(diagram.contains("| s_3_v2"))
    #expect(diagram.contains("s_3_v2 -->|\"accumulation"))
    #expect(diagram.contains("\(third) -->|\"accumulate"))
    #expect(diagram.contains("| s_3_v3"))
    #expect(!diagram.contains("s_3_v0 -->"))
    #expect(!diagram.contains("Storage (unversioned)"))
    #expect(diagram.contains("output.v3<br/>"))
    #expect(diagram.contains("scatter [indices]"))
    if detailed {
        #expect(diagram.contains("\(first) -.->|\"order\"| \(second)"))
        #expect(diagram.contains("\(second) -.->|\"read\"| \(third)"))
        #expect(diagram.contains("via indices"))
    } else {
        #expect(!diagram.contains("|\"order\"|"))
    }
}

@Test func SSAMermaidSharedHandleReadsTerminalTimeVersionsAndClobbersWorkspace() throws {
    let result = try HandwrittenNetworks.sharedProducer().normalized()
    let diagram = result.mermaidDetailedDiagram
    let h = try #require(result.storage.first { $0.name == "h" }).id.rawValue
    let scratch = try #require(result.storage.first { $0.name == "scratch" }).id.rawValue
    let first = try nodeID(diagram, containing: "T1 drain")
    let second = try nodeID(diagram, containing: "T2 reduceTree")
    let third = try nodeID(diagram, containing: "T3 reduceTree")
    #expect(diagram.contains("\(first) -->|\"overwrite (kills old contents) (elements)\"| s_\(h)_v1"))
    #expect(diagram.contains("s_\(h)_v1 -->|\"endpoint (elements)\"| \(second)"))
    #expect(diagram.contains("s_\(h)_v1 -->|\"endpoint (elements) via indices\"| \(third)"))
    #expect(!diagram.contains("s_\(h)_v0 -->"))
    #expect(!diagram.contains("s_\(scratch)_v1 -->"))
    #expect(diagram.contains("| s_\(scratch)_v2"))
    #expect(diagram.split(separator: "\n").filter { $0.contains("h.source") }.count == 1)
    #expect(diagram.contains("not proven fusion"))
}

@Test func SSAMermaidConditionalSeparatesEntryCompletionAndSelectedContents() throws {
    let result = try HandwrittenNetworks.conditionalOverwrite().normalized()
    let diagram = result.mermaidDetailedDiagram
    let branch = try nodeID(diagram, containing: "@1 if")
    let completion = try nodeID(diagram, containing: "@1 completion")
    let first = try nodeID(diagram, containing: "T1 drain")
    let second = try nodeID(diagram, containing: "T2 drain")
    let empty = try nodeID(diagram, containing: "[\"empty\"]")
    guard case let .conditional(_, _, _, _, joins) = result.body.operations[1].kind else {
        Issue.record("missing conditional")
        return
    }
    let join = try #require(joins.first)
    let prefix = "s_\(join.result.storage.rawValue)_v"
    #expect(diagram.contains("\(prefix)\(join.thenValue.generation) -->|\"then contents\"| \(prefix)\(join.result.generation)"))
    #expect(diagram.contains("\(prefix)0 -->|\"else contents\"| \(prefix)\(join.result.generation)"))
    #expect(diagram.contains("\(prefix)\(join.result.generation) -->|\"endpoint (elements)\"| \(second)"))
    #expect(diagram.contains("\(branch) -.->|\"entry\"| \(first)"))
    #expect(!diagram.contains("\(completion) -.->|\"entry\"| \(first)"))
    #expect(diagram.contains("\(completion) -.->|\"order\"| \(second)"))
    #expect(diagram.contains("\(branch) ==>|\"false\"| \(empty)"))
}

@Test func SSAMermaidShowsBindingJoinAndResolvedUses() throws {
    let binding = ValueBinding(SymbolID(0), "value")
    let program = Program(name: "bindingJoin", parameters: [], body:
        .varBinding(.value(binding, .swift(code("0"))), body: .sequence([
            .conditional(condition: .swift(code("flag")),
                         then: .assign(.value(binding.id, .swift(code("1")))),
                         else: .sequence([])),
            .check(code("validate(value)", captures: ["value": binding.id]), reads: []),
        ])))
    let result = try program.normalized()
    guard case let .conditional(_, yes, _, joins, _) = result.body.operations[1].kind,
          case let .binding(.value(updated, _)) = yes.operations[0].kind,
          case let .value(joined) = joins.first?.result,
          case let .binding(.value(initial, _)) = result.body.operations[0].kind
    else {
        Issue.record("missing binding join")
        return
    }
    let diagram = result.mermaidDetailedDiagram
    let check = try nodeID(diagram, containing: "validate(value)")
    #expect(diagram.contains("b_\(updated.id.rawValue) -->|\"then binding\"| b_\(joined.id.rawValue)"))
    #expect(diagram.contains("b_\(initial.id.rawValue) -->|\"else binding\"| b_\(joined.id.rawValue)"))
    #expect(diagram.contains("b_\(joined.id.rawValue) -.->|\"capture\"| \(check)"))
    #expect(diagram.contains("value join"))
    #expect(!diagram.contains("assign %"))
}

@Test func SSAMermaidIsDeterministicAndEscapesLabels() throws {
    let binding = ValueBinding(SymbolID(-1), "value \" | <tag>")
    func program() -> Program {
        Program(name: "quote \" | <tag>", parameters: [.value(binding)], body:
            .check(code("validate(value)", captures: ["value": binding.id]), reads: []))
    }
    let first = try program().normalized().mermaidDetailedDiagram
    let second = try program().normalized().mermaidDetailedDiagram
    #expect(first == second)
    #expect(first.contains("#34;"))
    #expect(first.contains("#124;"))
    #expect(first.contains("#60;tag#62;"))
    #expect(!first.contains("<tag>"))
    let empty = try Program(name: "empty", parameters: [], body: .sequence([])).normalized().mermaidDiagram
    #expect(empty.hasPrefix("flowchart TB\n"))
}

@Test func SSAMermaidNestedChecksRetainEntryAndAntiDependencies() throws {
    let storage = StorageID(0)
    let execution = Execution(backend: code("backend"), accessSafety: .serial(.supplied("serial")))
    let write = Statement.terminal(.drain(
        source: .endpoint(PullEndpoint(code("constant"), reads: [])),
        destination: .endpoint(PushEndpoint(code("sink"), writes: [StorageWrite(StorageRegion(storage), .overwrite)])),
        execution: execution
    ))
    let inner = Statement.conditional(condition: .swift(code("inner")),
                                      then: .check(code("validate()"), reads: [StorageRegion(storage)]),
                                      else: .sequence([]))
    let program = Program(name: "nestedCheck", parameters: [], storage: [StorageResource(storage, "buffer")],
                          body: .sequence([
                              .conditional(condition: .swift(code("outer")), then: inner, else: .sequence([])),
                              write,
                          ]))
    let result = try program.normalized()
    let diagram = result.mermaidDetailedDiagram
    let outer = try nodeID(diagram, containing: "@0 if")
    let outerCompletion = try nodeID(diagram, containing: "@0 completion")
    let innerEntry = try nodeID(diagram, containing: "@1 if")
    let innerCompletion = try nodeID(diagram, containing: "@1 completion")
    let check = try nodeID(diagram, containing: "validate()")
    let terminal = try nodeID(diagram, containing: "T1 drain")
    #expect(diagram.contains("\(outer) -.->|\"entry\"| \(innerEntry)"))
    #expect(diagram.contains("\(innerEntry) -.->|\"entry\"| \(check)"))
    #expect(!diagram.contains("\(innerCompletion) -.->|\"entry\"| \(check)"))
    #expect(diagram.contains("\(check) -.->|\"anti\"| \(terminal)"))
    #expect(diagram.contains("\(outerCompletion) -.->|\"order\"| \(terminal)"))
}
