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

@Test func typedBindingsShareLetVarAndAssignmentAcrossAllCategories() throws {
    let value = ValueBinding(SymbolID(0), "value")
    let pull = PullBinding(SymbolID(1), "pull")
    let push = PushBinding(SymbolID(2), "push")
    let producer = PullExpression.endpoint(PullEndpoint(code("producer"), reads: []))
    let consumer = PushExpression.endpoint(PushEndpoint(code("discard"), writes: []))
    let program = Program(name: "bindings", parameters: [], body:
        .varBinding(.value(value, .swift(code("0"))), body:
            .varBinding(.pull(pull, producer), body:
                .varBinding(.push(push, consumer), body: .sequence([
                    .assign(.value(value.id, .reference(value.id))),
                    .assign(.pull(pull.id, producer)),
                    .assign(.push(push.id, consumer)),
                    .terminal(.drain(source: .reference(pull.id), destination: .reference(push.id), execution: Execution(backend: code(".sequential()")))),
                ])))))
    try program.validateStructure()
    #expect(program.prettyPrinted.contains("assign %1 [pull]"))
    #expect(program.prettyPrinted.contains("assign %2 [push]"))
}

@Test func typedHandleParametersAreImmutableAndLetHandlesCannotBeAssigned() throws {
    let pull = PullBinding(SymbolID(0), "pull")
    let push = PushBinding(SymbolID(1), "push")
    let update = Statement.assign(.push(push.id, .reference(push.id)))
    let parameter = Program(name: "parameters", parameters: [.pull(pull), .push(push)], body: update)
    #expect(throws: StructureError.assignmentToImmutableBinding(push.id.symbol)) { try parameter.validateStructure() }
    let local = Program(name: "local", parameters: [], body:
        .letBinding(.push(push, .endpoint(PushEndpoint(code("discard"), writes: []))), body: update))
    #expect(throws: StructureError.assignmentToImmutableBinding(push.id.symbol)) { try local.validateStructure() }
}

@Test func rawIdentityCannotForgeAnInScopeReferenceOfAnotherCategory() throws {
    let value = ValueBinding(SymbolID(0), "value")
    let pull = PullBinding(SymbolID(1), "pull")
    let forged = PullID(value.id.symbol)
    let program = Program(name: "forged", parameters: [.value(value)], body:
        .letBinding(.pull(pull, .reference(forged)), body: .sequence([])))
    #expect(throws: StructureError.unboundSymbol(value.id.symbol)) { try program.validateStructure() }
    let duplicate = Program(name: "duplicate", parameters: [
        .value(value), .pull(PullBinding(value.id.symbol, "pull")),
    ], body: .sequence([]))
    #expect(throws: StructureError.duplicateSymbol(value.id.symbol)) { try duplicate.validateStructure() }
}

@Test func scalarCaptureCannotForgeANetworkBindingByReusingItsRawIdentity() throws {
    let pull = PullBinding(SymbolID(0), "pull")
    let value = ValueBinding(SymbolID(1), "value")
    let fragment = code("pull", captures: ["pull": ValueID(pull.id.symbol)])
    let program = Program(name: "capture", parameters: [.pull(pull)], body:
        .letBinding(.value(value, .swift(fragment)), body: .sequence([])))
    #expect(throws: StructureError.unboundSymbol(pull.id.symbol)) { try program.validateStructure() }
}

@Test func producerAndConsumerProductsStillRequireAtLeastTwoOperands() throws {
    let producer = Program(name: "pull", parameters: [], body:
        .letBinding(.pull(PullBinding(SymbolID(0), "pull"), .zip([])), body: .sequence([])))
    let consumer = Program(name: "push", parameters: [], body:
        .letBinding(.push(PushBinding(SymbolID(0), "push"), .contrazip([])), body: .sequence([])))
    for program in [producer, consumer] {
        #expect(throws: StructureError.invalidProductArity) { try program.validateStructure() }
    }
}
