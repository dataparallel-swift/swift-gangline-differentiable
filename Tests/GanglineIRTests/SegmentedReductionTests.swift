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

@Test func segmentedReductionIsAReusableLazyProducerWithAnExplicitSource() throws {
    let program = HandwrittenNetworks.segmentedProducer()
    try program.validateStructure()
    guard case let .sequence(statements) = program.body, statements.count == 2,
          case let .check(validation, _) = statements[0],
          case let .letBinding(.pull(totals, .segmentedReduce(.endpoint(source), offsets, initial, combining, semantics)), .sequence(drains)) = statements[1],
          drains.count == 3,
          case let .terminal(.drain(_, .endpoint(write), _)) = drains[0],
          case let .terminal(.drain(.map(.reference(first), _), _, _)) = drains[1],
          case let .terminal(.drain(.reference(second), _, _)) = drains[2]
    else {
        Issue.record("segmented producer lost its source or lazy sharing shape"); return
    }
    #expect(source.reads.first?.storage == write.writes.first?.region.storage)
    #expect(first == totals.id && second == totals.id)
    #expect(offsets.syntax.trimmedDescription == "offsets")
    #expect(offsets.references.count == 1)
    #expect(initial.syntax.trimmedDescription == "0")
    #expect(combining.syntax.trimmedDescription == "{ $0 + $1 }")
    #expect(validation.syntax.trimmedDescription == "try validateOffsets(offsets, sourceCount)")
    if case .addition = semantics {} else {
        Issue.record("lost declared addition")
    }
    #expect(program.prettyPrinted.contains("segment-order: unspecified"))
}

@Test(arguments: [0, 1, 2]) func segmentedReductionFragmentsKeepLexicalReferences(field: Int) throws {
    let missing = ValueID(99)
    let invalid = code("missing", captures: ["missing": missing])
    let source = PullExpression.endpoint(PullEndpoint(code("source"), reads: []))
    let reduction = PullExpression.segmentedReduce(source: source,
                                                   offsets: field == 0 ? invalid : code("offsets"),
                                                   initial: field == 1 ? invalid : code("identity"),
                                                   combining: field == 2 ? invalid : code("combine"))
    let program = Program(name: "captures", parameters: [], body:
        .letBinding(.pull(PullBinding(SymbolID(0), "totals"), reduction), body: .sequence([])))
    #expect(throws: StructureError.unboundSymbol(missing.symbol)) { try program.validateStructure() }
}

@Test func segmentedReductionDoesNotHideUnknownSourceStorage() throws {
    let missing = StorageID(99)
    let source = PullExpression.endpoint(PullEndpoint(code("source"), reads: [StorageRegion(missing)]))
    let program = Program(name: "source", parameters: [], body:
        .letBinding(.pull(PullBinding(SymbolID(0), "totals"),
                          .segmentedReduce(source: source, offsets: code("offsets"), initial: code("0"), combining: code("combine"))),
                    body: .sequence([])))
    #expect(throws: StructureError.unknownStorage(missing)) { try program.validateStructure() }
}

@Test func segmentedReductionCanRemainUnknownEvenWithVisibleAdditionSyntax() throws {
    let reduction = PullExpression.segmentedReduce(source: .endpoint(PullEndpoint(code("source"), reads: [])),
                                                   offsets: code("offsets"), initial: code("0"), combining: code("{ $0 + $1 }"))
    guard case let .segmentedReduce(_, _, _, _, semantics) = reduction else {
        Issue.record("expected segmented reduction"); return
    }
    if case .unknown = semantics {} else {
        Issue.record("algebra must not be inferred")
    }
    let program = Program(name: "unknown", parameters: [], body:
        .letBinding(.pull(PullBinding(SymbolID(0), "totals"), reduction), body: .sequence([])))
    try program.validateStructure()
    #expect(program.prettyPrinted.contains("(segmentedReduce"))
    #expect(program.prettyPrinted.contains("unknown"))
}

@Test func segmentOffsetsRemainSyntaxUntilRuntimeValidation() throws {
    // The core neither evaluates nor accepts/rejects concrete CSR data. Offset
    // validity and identity/associativity are supplied execution contracts.
    for offsets in ["[]", "[0]", "[0, 0, 3]", "[2, 4]", "[3, 1]"] {
        let program = Program(name: "offsets", parameters: [], body:
            .letBinding(.pull(PullBinding(SymbolID(0), "totals"),
                              .segmentedReduce(source: .endpoint(PullEndpoint(code("source"), reads: [])),
                                               offsets: code(offsets), initial: code("identity"), combining: code("combine"))),
                        body: .sequence([])))
        try program.validateStructure()
        #expect(program.prettyPrinted.contains(offsets))
    }
}
