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

import GanglineIR
import Testing

private func conditionalProgram(_ body: Statement, parameters: [Parameter] = []) -> Program {
    Program(name: "conditional", parameters: parameters, body: body)
}

@Test func conditionalOverwriteRetainsBothRegionsAndThePostBranchLiveRead() throws {
    let program = HandwrittenNetworks.conditionalOverwrite()
    try program.validateStructure()
    guard case let .letBinding(.pull(binding, .endpoint(source)), .sequence(statements)) = program.body,
          statements.count == 2,
          case let .conditional(.reference(flag), .terminal(.drain(_, .endpoint(write), _)), .sequence(empty)) = statements[0],
          case let .terminal(.drain(.reference(laterRead), .endpoint(output), _)) = statements[1]
    else {
        Issue.record("expected conditional overwrite followed by a live read"); return
    }
    #expect(empty.isEmpty)
    #expect(binding.id == laterRead)
    #expect(source.reads.first?.storage == write.writes.first?.region.storage)
    #expect(source.reads.first?.storage != output.writes.first?.region.storage)
    #expect(program.parameters.contains {
        if case let .value(p) = $0 {
            p.id == flag
        } else {
            false
        }
    })
    #expect(program.prettyPrinted.contains("(conditional"))
}

@Test func nestedConditionalsAllowOuterAssignmentsInAllThreeCategories() throws {
    let flag = ValueBinding(SymbolID(0), "flag")
    let value = ValueBinding(SymbolID(1), "value")
    let pull = PullBinding(SymbolID(2), "pull")
    let push = PushBinding(SymbolID(3), "push")
    let producer = PullExpression.endpoint(PullEndpoint(code("producer"), reads: []))
    let consumer = PushExpression.endpoint(PushEndpoint(code("discard"), writes: []))
    let assignments = Statement.sequence([
        .assign(.value(value.id, .swift(code("2")))),
        .assign(.pull(pull.id, producer)),
        .assign(.push(push.id, consumer)),
    ])
    let branch = Statement.conditional(condition: .swift(code("flag", captures: ["flag": flag.id])),
                                       then: assignments, else: .sequence([]))
    let program = conditionalProgram(.varBinding(.value(value, .swift(code("1"))), body:
        .varBinding(.pull(pull, producer), body:
            .varBinding(.push(push, consumer), body: .sequence([
                .conditional(condition: .reference(flag.id), then: branch, else: assignments),
                .terminal(.drain(source: .reference(pull.id), destination: .reference(push.id), execution: Execution(backend: code("backend")))),
            ])))), parameters: [.value(flag)])
    try program.validateStructure()
    #expect(program.prettyPrinted.split(separator: "\n").filter { $0.contains("(conditional") }.count == 2)
}

@Test(arguments: [true, false]) func bothConditionalRegionsAreValidatedWithoutEvaluatingThePredicate(inThen: Bool) throws {
    let missing = StorageID(99)
    let invalid = Statement.terminal(.drain(
        source: .endpoint(PullEndpoint(code("source"), reads: [StorageRegion(missing)])),
        destination: .endpoint(PushEndpoint(code("discard"), writes: [])), execution: Execution(backend: code("backend"))
    ))
    let program = conditionalProgram(.conditional(condition: .swift(code("false")),
                                                  then: inThen ? invalid : .sequence([]),
                                                  else: inThen ? .sequence([]) : invalid))
    #expect(throws: StructureError.unknownStorage(missing)) { try program.validateStructure() }
}

@Test func conditionReferencesMustBeInScopeAtEntry() throws {
    let local = ValueBinding(SymbolID(0), "flag")
    let program = conditionalProgram(.conditional(condition: .reference(local.id),
                                                  then: .letBinding(.value(local, .swift(code("true"))), body: .sequence([])),
                                                  else: .sequence([])))
    #expect(throws: StructureError.unboundSymbol(local.id.symbol)) { try program.validateStructure() }
    let fragment = conditionalProgram(.conditional(condition: .swift(code("flag", captures: ["flag": local.id])),
                                                   then: .sequence([]), else: .sequence([])))
    #expect(throws: StructureError.unboundSymbol(local.id.symbol)) { try fragment.validateStructure() }
}

@Test(arguments: [true, false]) func branchLocalBindingsDoNotEscape(toOtherBranch: Bool) throws {
    let local = ValueBinding(SymbolID(0), "local")
    let result = ValueBinding(SymbolID(1), "result")
    let declaration = Statement.letBinding(.value(local, .swift(code("1"))), body: .sequence([]))
    let use = Statement.letBinding(.value(result, .reference(local.id)), body: .sequence([]))
    let conditional = Statement.conditional(condition: .swift(code("true")), then: declaration,
                                            else: toOtherBranch ? use : .sequence([]))
    let program = conditionalProgram(toOtherBranch ? conditional : .sequence([conditional, use]))
    #expect(throws: StructureError.unboundSymbol(local.id.symbol)) { try program.validateStructure() }
}

@Test func exclusiveBranchesStillRequireGloballyUniqueIdentities() throws {
    let local = ValueBinding(SymbolID(0), "local")
    let declaration = Statement.letBinding(.value(local, .swift(code("1"))), body: .sequence([]))
    let program = conditionalProgram(.conditional(condition: .swift(code("true")), then: declaration, else: declaration))
    #expect(throws: StructureError.duplicateSymbol(local.id.symbol)) { try program.validateStructure() }
    let other = ValueBinding(SymbolID(1), "local")
    let valid = conditionalProgram(.conditional(condition: .swift(code("true")), then: declaration,
                                                else: .letBinding(.value(other, .swift(code("2"))), body: .sequence([]))))
    try valid.validateStructure()
}

@Test func conditionalsDoNotPermitAssignmentsToImmutableOuterBindings() throws {
    let value = ValueBinding(SymbolID(0), "value")
    let body = Statement.conditional(condition: .swift(code("false")),
                                     then: .assign(.value(value.id, .swift(code("2")))), else: .sequence([]))
    let program = conditionalProgram(.letBinding(.value(value, .swift(code("1"))), body: body))
    #expect(throws: StructureError.assignmentToImmutableBinding(value.id.symbol)) { try program.validateStructure() }
}

@Test func conditionalPrinterLabelsConditionAndBothEmptyBranches() throws {
    let program = conditionalProgram(.conditional(condition: .swift(code("true")), then: .sequence([]), else: .sequence([])))
    try program.validateStructure()
    #expect(program.prettyPrinted == """
    (program conditional
      (parameters)
      (storage)
      (disjoint-storage)
      (conditional
        (condition
          (swift
            true
          )
        )
        (then
          (sequence)
        )
        (else
          (sequence)
        )
      )
    )
    """)
}
