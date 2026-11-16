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

@Test func validationCheckStaysInsideItsConditionalBeforeTheDrain() throws {
    let flag = ValueBinding(SymbolID(0), "flag")
    let buffer = ValueBinding(SymbolID(1), "buffer")
    let resource = StorageID(0)
    let read = StorageRegion(resource)
    let check = Statement.check(code("try validate(buffer)", captures: ["buffer": buffer.id]), reads: [read])
    let drain = Statement.terminal(.drain(
        source: .endpoint(PullEndpoint(code("buffer.source", captures: ["buffer": buffer.id]), reads: [read])),
        destination: .endpoint(PushEndpoint(code("discard"), writes: [])),
        execution: Execution(backend: code("backend"))
    ))
    let program = Program(
        name: "checked",
        parameters: [.value(flag), .value(buffer)],
        storage: [StorageResource(resource, "buffer", provenance: .borrowed(buffer.id))],
        body: .conditional(condition: .reference(flag.id), then: .sequence([check, drain]), else: .sequence([]))
    )
    try program.validateStructure()
    guard case let .conditional(_, .sequence(statements), .sequence(empty)) = program.body,
          statements.count == 2,
          case let .check(fragment, reads) = statements[0],
          case .terminal(.drain) = statements[1]
    else {
        Issue.record("validation lost its branch or execution position"); return
    }
    #expect(empty.isEmpty)
    #expect(fragment.syntax.trimmedDescription == "try validate(buffer)")
    #expect(reads.first?.storage == resource)
    #expect(program.prettyPrinted.contains("(check"))
    #expect(program.prettyPrinted.contains("try validate(buffer)"))
}

@Test func validationCheckReferencesMustBeDeclared() throws {
    let missing = ValueID(99)
    let program = Program(name: "missing", parameters: [], body:
        .check(code("try validate(input)", captures: ["input": missing]), reads: []))
    #expect(throws: StructureError.unboundSymbol(missing.symbol)) { try program.validateStructure() }
}

@Test func validationCheckReadRegionsAreStructurallyValidated() throws {
    let missing = StorageID(99)
    let program = Program(name: "missing", parameters: [], body:
        .check(code("try validate()"), reads: [StorageRegion(missing)]))
    #expect(throws: StructureError.unknownStorage(missing)) { try program.validateStructure() }
    let id = StorageID(0)
    let capture = ValueID(99)
    let view = StorageRegion(id, mapping: code("mapping", captures: ["mapping": capture]))
    let invalidView = Program(name: "view", parameters: [], storage: [StorageResource(id, "input")], body:
        .check(code("validate()"), reads: [view]))
    #expect(throws: StructureError.unboundSymbol(capture.symbol)) { try invalidView.validateStructure() }
}

@Test func unreachableValidationChecksAreStillStructurallyChecked() throws {
    let missing = StorageID(99)
    let program = Program(name: "branch", parameters: [], body:
        .conditional(condition: .swift(code("false")), then:
            .check(code("try validate()"), reads: [StorageRegion(missing)]), else: .sequence([])))
    #expect(throws: StructureError.unknownStorage(missing)) { try program.validateStructure() }
}

@Test func validationOfScalarOnlyInputsNeedsNoStorageRegions() throws {
    let count = ValueBinding(SymbolID(0), "count")
    let program = Program(name: "count", parameters: [.value(count)], body:
        .check(code("try validateCount(count)", captures: ["count": count.id]), reads: []))
    try program.validateStructure()
    #expect(program.prettyPrinted.contains("(reads)"))
}
