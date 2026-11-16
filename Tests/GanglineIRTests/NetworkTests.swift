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
import SwiftSyntax
import Testing

@Test func networkExpressionsPreserveRoutingAndOpaqueSoAStorage() throws {
    let source = ValueBinding(SymbolID(0), "source")
    let soa = ValueBinding(SymbolID(1), "soa")
    let domain = ValueBinding(SymbolID(2), "domain")
    let scale = ValueBinding(SymbolID(3), "scale")
    let routes = ValueBinding(SymbolID(4), "routes")
    let mapped = PullBinding(SymbolID(5), "mapped")
    let inputStorage = StorageResource(StorageID(0), "input")
    let outputStorage = StorageResource(StorageID(1), "SoA output")
    let shape = code("domain", captures: ["domain": domain.id])
    let index = code("{ [routes[$0[0]]] }", captures: ["routes": routes.id])
    let pull = PullExpression.endpoint(PullEndpoint(
        code("Pull(shape: domain, from: source)", captures: ["domain": domain.id, "source": source.id]),
        shape: shape, reads: [StorageRegion(inputStorage.id)]
    ))
    let push = PushExpression.endpoint(PushEndpoint(
        code("soa.accumulating", captures: ["soa": soa.id]), shape: shape,
        writes: [StorageWrite(StorageRegion(outputStorage.id), .accumulate)]
    ))
    let program = Program(name: "routed", parameters: [.value(source), .value(soa), .value(domain), .value(scale), .value(routes)], storage: [inputStorage, outputStorage], body:
        .letBinding(.pull(mapped, .map(source: pull, transform: code("{ $0 * scale }", captures: ["scale": scale.id]))), body:
            .terminal(.drain(source: .gather(source: .reference(mapped.id), shape: shape, index: index),
                             destination: .scatter(destination: push, shape: shape, index: index),
                             execution: Execution(backend: code(".sequential()"))))))
    try program.validateStructure()
    for node in ["(pull", "(push", "(map", "(gather", "(scatter", "(accumulate", "(drain"] {
        #expect(program.prettyPrinted.contains(node))
    }
    #expect(mapped.type == nil)
    #expect(program.prettyPrinted.contains("scale@"))
    #expect(program.prettyPrinted.contains("->%3"))
    #expect(program.prettyPrinted.contains("mapping: unknown"))
}

@Test func discardAndEndpointCompositionDoNotRequireAnArrayDestination() throws {
    let domain = ValueBinding(SymbolID(0), "domain")
    let shape = code("domain", captures: ["domain": domain.id])
    let source = PullExpression.endpoint(PullEndpoint(code("Pull(shape: domain) { $0[0] }", captures: ["domain": domain.id]), shape: shape, reads: []))
    let discard = PushExpression.endpoint(PushEndpoint(code("Push(shape: domain) { _, _ in }", captures: ["domain": domain.id]), shape: shape, writes: []))
    let destination = PushExpression.contramap(destination: .contrazip([discard, discard]), auxiliary: [source],
                                               transform: code("{ input, auxiliary in (input.0 + auxiliary, input.1) }"))
    let program = Program(name: "discard", parameters: [.value(domain)], body:
        .terminal(.drain(source: .zip([source, source]), destination: destination, execution: Execution(backend: code(".sequential()")))))
    try program.validateStructure()
    #expect(program.storage.isEmpty)
    #expect(program.prettyPrinted.contains("(contramap"))
    #expect(program.prettyPrinted.contains("(contrazip"))
    #expect(program.prettyPrinted.contains("(writes)"))
}

@Test func reductionsAreStatementsWithTheirActualAlgorithmAndRuntimeArguments() throws {
    let input = ValueBinding(SymbolID(0), "input")
    let output = ValueBinding(SymbolID(1), "output")
    let scratch = ValueBinding(SymbolID(2), "scratch")
    let backend = ValueBinding(SymbolID(3), "backend")
    let context = ValueBinding(SymbolID(4), "context")
    let chunks = ValueBinding(SymbolID(5), "chunks")
    let inputStorage = StorageResource(StorageID(0), "input")
    let outputStorage = StorageResource(StorageID(1), "output")
    let scratchStorage = StorageResource(StorageID(2), "scratch")
    let reduction = Reduction(
        source: .endpoint(PullEndpoint(code("Pull(from: input)", captures: ["input": input.id]), reads: [StorageRegion(inputStorage.id)])),
        initial: code(".zero"), combining: code("{ lhs, rhs in lhs + rhs }"),
        output: .endpoint(PushEndpoint(code("scalarSink(output)", captures: ["output": output.id]),
                                       writes: [StorageWrite(StorageRegion(outputStorage.id), .overwrite)])),
        scratch: Workspace(code("scratch", captures: ["scratch": scratch.id]), regions: [StorageRegion(scratchStorage.id)]),
        execution: Execution(backend: code("backend", captures: ["backend": backend.id]),
                             context: code("context", captures: ["context": context.id]), awaits: true, tryKind: .propagate)
    )
    let program = Program(name: "reductions", parameters: [.value(input), .value(output), .value(scratch), .value(backend), .value(context), .value(chunks)],
                          storage: [inputStorage, outputStorage, scratchStorage], body: .sequence([
                              .terminal(.reduceTree(reduction)),
                              .terminal(.reduceChunks(reduction, chunkCount: code("chunks", captures: ["chunks": chunks.id]))),
                          ]))
    try program.validateStructure()
    #expect(program.prettyPrinted.contains("(reduceTree"))
    #expect(program.prettyPrinted.contains("(reduceChunks"))
    #expect(program.prettyPrinted.contains("(chunkCount"))
    #expect(program.prettyPrinted.contains("try=propagate await=true"))
    #expect(program.prettyPrinted.contains("->%5"))
}

@Test func bindingTypesAreOptionalSwiftSyntaxWithoutAClosedElementUniverse() throws {
    let inferred = ValueBinding(SymbolID(0), "inferred")
    let annotated = ValueBinding(SymbolID(1), "annotated", type: annotation("Pull<Rank, Failure, Custom.Element>"))
    let program = Program(name: "types", parameters: [.value(inferred), .value(annotated)], body: .sequence([]))
    try program.validateStructure()
    #expect(inferred.type == nil)
    #expect(annotated.type?.syntax.trimmedDescription == "Pull<Rank, Failure, Custom.Element>")
    #expect(program.prettyPrinted.contains("%0 inferred\n"))
    #expect(program.prettyPrinted.contains("%1 annotated: Pull<Rank, Failure, Custom.Element>"))
}

@Test func varAssignmentIsDistinctFromStorageMutationAndLetAssignmentFails() throws {
    let value = ValueBinding(SymbolID(0), "value")
    let update = Statement.assign(.value(value.id, .swift(code("someRuntimeValue()"))))
    let mutable = Program(name: "var", parameters: [], body: .varBinding(.value(value, .swift(code("0"))), body: update))
    try mutable.validateStructure()
    let immutable = Program(name: "let", parameters: [], body: .letBinding(.value(value, .swift(code("0"))), body: update))
    #expect(throws: StructureError.assignmentToImmutableBinding(value.id.symbol)) { try immutable.validateStructure() }
    let parameter = Program(name: "parameter", parameters: [.value(value)], body: update)
    #expect(throws: StructureError.assignmentToImmutableBinding(value.id.symbol)) { try parameter.validateStructure() }
}

@Test func scopesAreLexicalAndIdentityIsIndependentOfDebugNames() throws {
    let a = ValueBinding(SymbolID(0), "same")
    let b = ValueBinding(SymbolID(1), "same")
    let independent = Program(name: "identity", parameters: [.value(a), .value(b)], body: .sequence([]))
    try independent.validateStructure()
    let duplicate = Program(name: "duplicate", parameters: [.value(a), .value(a)], body: .sequence([]))
    #expect(throws: StructureError.duplicateSymbol(a.id.symbol)) { try duplicate.validateStructure() }
    let escape = Program(name: "escape", parameters: [], body: .sequence([
        .letBinding(.value(a, .swift(code("0"))), body: .sequence([])),
        .letBinding(.value(b, .reference(a.id)), body: .sequence([])),
    ]))
    #expect(throws: StructureError.unboundSymbol(a.id.symbol)) { try escape.validateStructure() }
    let recursive = Program(name: "recursive", parameters: [], body: .letBinding(.value(a, .reference(a.id)), body: .sequence([])))
    #expect(throws: StructureError.unboundSymbol(a.id.symbol)) { try recursive.validateStructure() }
}

@Test func suppliedCaptureOccurrencesAreCheckedWithoutReimplementingSwiftNameLookup() throws {
    let captured = ValueBinding(SymbolID(0), "captured")
    let result = ValueBinding(SymbolID(1), "result")
    let fragment = code("captured + 1", captures: ["captured": captured.id])
    let unbound = Program(name: "unbound", parameters: [], body: .letBinding(.value(result, .swift(fragment)), body: .sequence([])))
    #expect(throws: StructureError.unboundSymbol(captured.id.symbol)) { try unbound.validateStructure() }
    let foreign = SwiftFragment(code("0").syntax, references: fragment.references)
    let outside = Program(name: "outside", parameters: [.value(captured)], body: .letBinding(.value(result, .swift(foreign)), body: .sequence([])))
    #expect(throws: StructureError.referenceOutsideFragment(captured.id.symbol)) { try outside.validateStructure() }
    let duplicate = SwiftFragment(fragment.syntax, references: fragment.references + fragment.references)
    let repeated = Program(name: "repeated", parameters: [.value(captured)], body: .letBinding(.value(result, .swift(duplicate)), body: .sequence([])))
    #expect(throws: StructureError.duplicateFragmentReference) { try repeated.validateStructure() }
}

@Test func fragmentsKeepTupleProjectionLiteralsAndLocalShadowingInSwiftSyntax() throws {
    let outer = ValueBinding(SymbolID(0), "value")
    let result = ValueBinding(SymbolID(1), "result")
    let parsed = code("(value, { value in value.0 + 2.5 })")
    let visitor = NamedReferences(viewMode: .sourceAccurate)
    visitor.walk(parsed.syntax)
    let fragment = try SwiftFragment(parsed.syntax, references: [SwiftReference(#require(visitor.nodes.first), binding: outer.id)])
    let program = Program(name: "shadowing", parameters: [.value(outer)], body: .letBinding(.value(result, .swift(fragment)), body: .sequence([])))
    try program.validateStructure()
    #expect(fragment.references.count == 1)
    #expect(fragment.syntax.trimmedDescription == "(value, { value in value.0 + 2.5 })")
    #expect(program.prettyPrinted.contains("value@1->%0"))
}

@Test func resourceAndProductMetadataErrorsAreRejected() throws {
    let unknown = StorageID(99)
    let program = Program(name: "unknown", parameters: [], body: .terminal(.drain(
        source: .endpoint(PullEndpoint(code("externalSource"), reads: [StorageRegion(unknown)])),
        destination: .endpoint(PushEndpoint(code("discard"), writes: [])), execution: Execution(backend: code(".sequential()"))
    )))
    #expect(throws: StructureError.unknownStorage(unknown)) { try program.validateStructure() }
    let duplicate = Program(name: "duplicate", parameters: [], storage: [StorageResource(unknown, "a"), StorageResource(unknown, "b")], body: .sequence([]))
    #expect(throws: StructureError.duplicateStorage(unknown)) { try duplicate.validateStructure() }
    let arity = Program(name: "arity", parameters: [], body: .letBinding(.pull(PullBinding(SymbolID(0), "bad"), .zip([])), body: .sequence([])))
    #expect(throws: StructureError.invalidProductArity) { try arity.validateStructure() }
}

@Test func prettyPrinterShowsStatementsWithoutScalarOrArrayValueNodes() throws {
    let value = ValueBinding(SymbolID(0), "count", type: annotation("Int"))
    let program = Program(name: "tiny", parameters: [], body: .varBinding(.value(value, .swift(code("0"))), body: .assign(.value(value.id, .swift(code("7"))))))
    try program.validateStructure()
    #expect(program.prettyPrinted == """
    (program tiny
      (parameters)
      (storage)
      (disjoint-storage)
      (var %0 count: Int
        (swift
          0
        )
        (assign %0
          (swift
            7
          )
        )
      )
    )
    """)
}

@Test func memberNamesAreNotFreeCaptureOccurrences() throws {
    let routing = ValueBinding(SymbolID(0), "routing")
    let indices = ValueBinding(SymbolID(1), "indices")
    let result = ValueBinding(SymbolID(2), "result")
    let fragment = code("routing.indices", captures: ["routing": routing.id, "indices": indices.id])
    #expect(fragment.references.count == 1)
    #expect(fragment.references.first?.binding == routing.id)
    let member = try #require(fragment.syntax.as(MemberAccessExprSyntax.self)?.declName)
    let invalid = SwiftFragment(fragment.syntax, references: [SwiftReference(member, binding: indices.id)])
    let program = Program(name: "badMember", parameters: [.value(routing), .value(indices)], body:
        .letBinding(.value(result, .swift(invalid)), body: .sequence([])))
    #expect(throws: StructureError.memberNameReference(indices.id.symbol)) { try program.validateStructure() }
}
