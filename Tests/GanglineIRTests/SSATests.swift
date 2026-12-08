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
import SwiftSyntax
import Testing

/// Optional normalized fixture export for inspecting storage versions and dependencies.
@Test func SSAInspectionFixtures() throws {
    let programs: [(String, Program)] = [
        ("shared-producer", HandwrittenNetworks.sharedProducer()),
        ("write-thrice", HandwrittenNetworks.writeThrice()),
        ("conditional-overwrite", HandwrittenNetworks.conditionalOverwrite()),
    ]
    let directory = ProcessInfo.processInfo.environment["GANGLINE_IR_DIAGRAM_DIRECTORY"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    if let directory {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    for (name, program) in programs {
        let normalized = try program.normalized()
        if let directory {
            try normalized.prettyPrinted.write(to: directory.appendingPathComponent(name + "-ssa.txt"), atomically: true, encoding: .utf8)
            try normalized.mermaidDiagram.write(to: directory.appendingPathComponent(name + "-ssa.mmd"), atomically: true, encoding: .utf8)
            try normalized.mermaidDetailedDiagram.write(to: directory.appendingPathComponent(name + "-ssa-detailed.mmd"), atomically: true, encoding: .utf8)
        }
    }
}

private func terminals(_ region: NormalizedRegion) -> [TerminalEffects] {
    region.operations.compactMap {
        switch $0.kind {
        case let .terminal(_, effects): effects
        default: nil
        }
    }
}

@Test func SSASharedProducerBindsPreconstructedSourceAtEachTerminal() throws {
    let result = try HandwrittenNetworks.sharedProducer().normalized()
    let effects = terminals(result.body)
    #expect(effects.count == 3)
    let h = try #require(result.storage.first { $0.name == "h" }?.id)
    let produced = try #require(effects[0].writes.first { $0.result.storage == h })
    #expect(produced.killsPrevious)
    #expect(produced.result.generation == 1)
    for consumer in effects.dropFirst() {
        #expect(consumer.reads.contains { $0.version == produced.result && $0.reason == .endpoint })
    }
    let materialize = result.body.operations[1].id
    #expect(result.body.operations[2].dependencies.contains { $0.operation == materialize && $0.kind == .read })
    #expect(result.body.operations[3].dependencies
        .contains { $0.operation == result.body.operations[2].id && $0.kind == .write })
    // Scratch is a clobbered full workspace, not a read of uninitialized contents.
    let scratch = try #require(result.storage.first { $0.name == "scratch" }?.id)
    #expect(!effects[1].reads.contains { $0.version.storage == scratch })
    #expect(effects[2].writes.first { $0.result.storage == scratch }?.result.generation == 2)
}

@Test func SSAWriteThriceKillsThenAccumulatesThroughThreeVersions() throws {
    let result = try HandwrittenNetworks.writeThrice().normalized()
    let effects = terminals(result.body)
    let first = try #require(effects[0].writes.first)
    #expect(first.killsPrevious)
    #expect(!effects[0].reads.contains { $0.version.storage == first.result.storage })
    for i in 1 ... 2 {
        let write = try #require(effects[i].writes.first)
        #expect(write.previous == effects[i - 1].writes.first?.result)
        #expect(!write.killsPrevious)
        #expect(effects[i].reads.contains { $0.version == write.previous && $0.reason == .accumulation })
    }
    #expect(effects[2].writes.first?.result.generation == 3)
}

@Test func SSAConditionalOverwriteJoinsEntryOnUnchangedArmAndReadsJoin() throws {
    let result = try HandwrittenNetworks.conditionalOverwrite().normalized()
    guard case let .conditional(_, yes, no, bindings, storage) = result.body.operations[1].kind else {
        Issue.record("missing structured conditional")
        return
    }
    #expect(bindings.isEmpty && no.operations.isEmpty)
    let join = try #require(storage.first)
    #expect(join.elseValue.generation == 0)
    #expect(join.thenValue == terminals(yes).first?.writes.first?.result)
    #expect(join.result != join.thenValue && join.result != join.elseValue)
    #expect(terminals(result.body).last?.reads.contains { $0.version == join.result } == true)
    #expect(result.body.operations.last?.dependencies
        .contains { $0.operation == result.body.operations[1].id && $0.kind == .read } == true)
}

@Test func SSASegmentedProducerKeepsLazyStorageAndPassiveConstructionCaptures() throws {
    let result = try HandwrittenNetworks.segmentedProducer().normalized()
    #expect(result.body.operations.count == 5)
    guard case .check = result.body.operations[0].kind,
          case let .binding(.pull(_, .segmentedReduce(_, offsets, _, _, _))) = result.body.operations[1].kind
    else {
        Issue.record("lost validation/construction")
        return
    }
    #expect(offsets.references.count == 1)
    let effects = terminals(result.body)
    let replacement = try #require(effects[0].writes.first?.result)
    #expect(effects[1].reads.contains { $0.version == replacement })
    #expect(effects[2].reads.contains { $0.version == replacement })
}

@Test func SSASyntheticOverwritesPreserveUntouchedStorage() throws {
    let routed = try HandwrittenNetworks.routedOverwrite().normalized()
    let routedEffects = try #require(terminals(routed.body).first)
    let routedWrite = try #require(routedEffects.writes.first)
    #expect(!routedWrite.killsPrevious)
    #expect(routedEffects.reads.contains { $0.version == routedWrite.previous })

    let component = try HandwrittenNetworks.componentOverwrite().normalized()
    let componentEffects = try #require(terminals(component.body).first)
    let componentWrite = try #require(componentEffects.writes.first)
    #expect(!componentWrite.killsPrevious)
    #expect(componentWrite.region.view.physicalAccess == .enclosingElement)
    #expect(componentWrite.region.view.retarget != nil)
    #expect(componentEffects.reads.contains {
        $0.version == componentWrite.previous && $0.reason == .endpoint
    })
}

private let serial = Execution(backend: code(".sequential()"), accessSafety: .serial(.supplied("sequential")))
private func whole(_ id: Int, coverage: Coverage = .full) -> StorageRegion {
    StorageRegion(StorageID(id), view: ViewContract(
        key: "whole",
        selection: .wholeElements,
        coverage: coverage,
        physicalAccess: .disjointElements
    ))
}

private func source(_ id: Int) -> PullExpression {
    .endpoint(PullEndpoint(code("source"), reads: [whole(id)]))
}

private func sink(_ id: Int, behavior: WriteBehavior = .overwrite) -> PushExpression {
    .endpoint(PushEndpoint(code("sink"), writes: [StorageWrite(whole(id), behavior)]))
}

private func program(_ body: Statement, count: Int = 3, disjoint: Bool = true) -> Program {
    let storage = (0 ..< count).map { StorageResource(StorageID($0), "s\($0)") }
    let relations = (0 ..< count).flatMap { a in
        (a + 1 ..< count).map {
            DisjointStorage(StorageID(a), StorageID($0), evidence: .supplied("distinct ranges"))
        }
    }
    return Program(
        name: "ssa",
        parameters: [],
        storage: storage,
        disjointStorage: disjoint ? relations : [],
        body: body
    )
}

private func drain(_ p: PullExpression, _ q: PushExpression) -> Statement {
    .terminal(.drain(source: p, destination: q, execution: serial))
}

@Test func SSABothSidedAndNestedWritesUseDistinctVersionsWithoutUnneededJoins() throws {
    let nested = Statement.conditional(
        condition: .swift(code("nested")),
        then: drain(source(0), sink(1)),
        else: .sequence([])
    )
    let body = Statement.sequence([
        .conditional(condition: .swift(code("flag")), then: nested, else: drain(source(2), sink(1))),
        .conditional(condition: .swift(code("unchanged")), then: .sequence([]), else: .sequence([])),
        drain(source(1), sink(0)),
    ])
    let result = try program(body).normalized()
    guard case let .conditional(_, yes, no, _, joins) = result.body.operations[0].kind,
          case let .conditional(_, _, _, _, inner) = yes.operations[0].kind,
          case let .conditional(_, _, _, _, empty) = result.body.operations[1].kind
    else {
        Issue.record("missing branches")
        return
    }
    #expect(empty.isEmpty)
    let join = try #require(joins.first)
    #expect(join.thenValue == inner.first?.result)
    #expect(join.elseValue == terminals(no).first?.writes.first?.result)
    #expect(Set([join.result, join.thenValue, join.elseValue]).count == 3)
    #expect(terminals(result.body).first?.reads.first?.version == join.result)
}

@Test func SSABindingsAndExactCapturesFreezeConstructionValuesAndPreserveMemberNames() throws {
    let scale = ValueBinding(SymbolID(40), "scale")
    let snapshot = ValueBinding(SymbolID(41), "snapshot")
    let network = PullBinding(SymbolID(42), "network")
    let expression = code(
        "{ value in snapshot.scale + snapshot + value + __gangline_ssa_0 }",
        captures: ["snapshot": snapshot.id]
    )
    let body = Statement.varBinding(
        .value(scale, .swift(code("1"))),
        body: .letBinding(
            .value(snapshot, .reference(scale.id)),
            body: .letBinding(
                .pull(network, .map(source: source(0), transform: expression)),
                body: .sequence([
                    .assign(.value(scale.id, .swift(code("2")))),
                    drain(.reference(network.id), sink(1)),
                ])
            )
        )
    )
    let result = try program(body).normalized()
    guard case let .binding(.value(original, _)) = result.body.operations[0].kind,
          case let .binding(.value(saved, .reference(savedFrom))) = result.body.operations[1].kind,
          case let .binding(.pull(_, .map(_, transform))) = result.body.operations[2].kind,
          case let .binding(.value(reassigned, _)) = result.body.operations[3].kind
    else {
        Issue.record("missing immutable definitions")
        return
    }
    #expect(original.id == savedFrom && reassigned.id != original.id)
    #expect(transform.references.count == 2)
    #expect(transform.references.allSatisfy { $0.binding == saved.id })
    #expect(transform.syntax.trimmedDescription.contains(".scale"))
    #expect(transform.syntax.trimmedDescription.contains("value + __gangline_ssa_0"))
    // Every reference occurrence must belong to the final rewritten syntax root.
    let wrapper = Program(
        name: "rewritten",
        parameters: [.value(saved)],
        body: .check(transform, reads: [])
    )
    try wrapper.validateStructure()
    #expect(result.body.operations[2].dependencies
        .contains { $0.operation == result.body.operations[1].id && $0.kind == .value })
}

@Test func SSARejectsImplicitMutableClosureCaptureAndAcceptsExplicitCaptureList() throws {
    let value = ValueBinding(SymbolID(0), "value")
    func input(_ fragment: SwiftFragment) -> Program {
        program(.varBinding(
            .value(value, .swift(code("1"))),
            body: drain(.map(source: source(0), transform: fragment), sink(1))
        ))
    }
    #expect(throws: NormalizationError.unsupportedMutableCapture(value.id.symbol)) {
        try input(code("{ value * $0 }", captures: ["value": value.id])).normalized()
    }
    let tree = code("{ [saved = value] x in saved * x }")
    let visitor = NamedReferences(viewMode: .sourceAccurate)
    visitor.walk(tree.syntax)
    let capture = try #require(visitor.nodes.first { $0.baseName.text == "value" })
    let fragment = SwiftFragment(tree.syntax, references: [SwiftReference(capture, binding: value.id)])
    _ = try input(fragment).normalized()
}

@Test func SSAJoinsAllBindingCategoriesAndKeepsBranchLocalsScoped() throws {
    let value = ValueBinding(SymbolID(0), "v")
    let pull = PullBinding(SymbolID(1), "p")
    let push = PushBinding(SymbolID(2), "q")
    let local = ValueBinding(SymbolID(3), "local")
    let change = Statement.letBinding(.value(local, .swift(code("5"))), body: .sequence([
        .assign(.value(value.id, .reference(local.id))),
        .assign(.pull(pull.id, source(1))),
        .assign(.push(push.id, sink(2))),
    ]))
    let body = Statement.varBinding(
        .value(value, .swift(code("0"))),
        body: .varBinding(
            .pull(pull, source(0)),
            body: .varBinding(
                .push(push, sink(1)),
                body: .sequence([
                    .conditional(condition: .swift(code("flag")), then: change, else: .sequence([])),
                    drain(.reference(pull.id), .reference(push.id)),
                ])
            )
        )
    )
    // The selected p can read s1 while q can write s1. Without correlated
    // choice analysis this is conservatively checked as a same-index update.
    let result = try program(body).normalized()
    guard case let .conditional(_, yes, no, joins, _) = result.body.operations[3].kind else {
        Issue.record("missing join")
        return
    }
    #expect(joins.count == 3 && no.operations.isEmpty && yes.operations.count == 4)
    let effects = try #require(terminals(result.body).first)
    #expect(Set(effects.reads.filter { $0.reason == .endpoint }.map { $0.version.storage }) == [
        StorageID(0),
        StorageID(1),
    ])
    #expect(Set(effects.writes.map { $0.result.storage }) == [StorageID(1), StorageID(2)])
    #expect(effects.writes.allSatisfy { !$0.killsPrevious && $0.conditional })
    guard case let .terminal(.drain(.reference(p), .reference(q), _), _) = result.body.operations[4].kind else {
        Issue.record("missing selected handles")
        return
    }
    #expect(joins.contains {
        if case let .pull(b) = $0.result {
            b.id == p
        } else {
            false
        }
    })
    #expect(joins.contains {
        if case let .push(b) = $0.result {
            b.id == q
        } else {
            false
        }
    })
}

@Test func SSAOrderedChecksReadWithoutWritingAndStayInsideTheirBranch() throws {
    let input = program(.sequence([
        drain(source(0), sink(1)),
        .conditional(
            condition: .swift(code("flag")),
            then: .check(code("try validate()"), reads: [whole(1)]),
            else: .sequence([])
        ),
        drain(source(2), sink(1)),
    ]))
    let result = try input.normalized()
    guard case let .conditional(_, yes, no, _, joins) = result.body.operations[1].kind,
          case let .check(_, reads) = yes.operations[0].kind
    else {
        Issue.record("missing check")
        return
    }
    #expect(joins.isEmpty && no.operations.isEmpty)
    #expect(yes.operations[0].dependencies
        .contains { $0.operation == result.body.operations[1].id && $0.kind == .entry })
    #expect(reads.first?.version == terminals(result.body).first?.writes.first?.result)
    let last = result.body.operations[2]
    #expect(last.dependencies.contains { $0.operation == yes.operations[0].id && $0.kind == .anti })
    #expect(last.dependencies.contains { $0.operation == result.body.operations[1].id && $0.kind == .order })
    #expect(terminals(result.body).last?.writes.first?.result.generation == 2)
}

@Test func SSANegativeAliasAndCoverageCasesAreConservative() throws {
    #expect(throws: NormalizationError.unknownDisjointness(StorageID(1), StorageID(0))) {
        try program(drain(source(0), sink(1)), disjoint: false).normalized()
    }
    // Also reject aliases hidden across otherwise separate terminals.
    #expect(throws: NormalizationError.unknownDisjointness(StorageID(1), StorageID(0))) {
        try program(.sequence([.check(code("check()"), reads: [whole(0)]),
                               drain(.endpoint(PullEndpoint(code("constant"), reads: [])), sink(1))]), disjoint: false)
            .normalized()
    }
    let nonmatching = PullExpression.gather(
        source: source(0),
        shape: code("shape"),
        index: code("route"),
        routing: RoutingContract(
            key: "shift",
            inBounds: .supplied("bounds"),
            injective: .supplied("unique")
        )
    )
    #expect(throws: NormalizationError.unsupportedOverlap(StorageID(0))) {
        try program(drain(nonmatching, sink(0))).normalized()
    }
    let partial = PushExpression.scatter(
        destination: sink(1),
        shape: code("shape"),
        index: code("route"),
        routing: RoutingContract(
            key: "partial",
            inBounds: .supplied("bounds"),
            injective: .supplied("unique"),
            coverage: .partial
        )
    )
    let result = try program(drain(source(0), partial)).normalized()
    #expect(terminals(result.body).first?.writes.first?.killsPrevious == false)
    #expect(terminals(result.body).first?.reads.contains { $0.reason == .preservation } == true)
}

@Test func SSADiscardEmptyRegionsAndRepeatedReadOnlyAliasesAreValid() throws {
    let discard = PushExpression.endpoint(PushEndpoint(code("discard"), writes: []))
    let empty = try program(.sequence([])).normalized()
    #expect(empty.body.operations.isEmpty && empty.finalStorage.allSatisfy { $0.generation == 0 })
    let result = try program(drain(.zip([source(0), source(1)]), discard), disjoint: false).normalized()
    #expect(terminals(result.body).first?.writes.isEmpty == true)
    #expect(result.finalStorage.allSatisfy { $0.generation == 0 })
    // Empty routing syntax is not interpreted at compile time. Its conservative
    // may-write version preserves the entry value; no full coverage is invented.
    let routed = PushExpression.scatter(destination: sink(1), shape: code("[0]"), index: code("{ $0 }"))
    let conservative = try program(drain(source(0), routed)).normalized()
    #expect(terminals(conservative.body).first?.writes.first?.killsPrevious == false)
}

@Test func SSAUnknownSafetyCustomWritesAndUncontractedParametersFailExplicitly() {
    let unknown = Statement.terminal(.drain(
        source: source(0),
        destination: sink(1),
        execution: Execution(backend: code("backend"))
    ))
    #expect(throws: NormalizationError.missingAccessSafety) { try program(unknown).normalized() }
    #expect(throws: NormalizationError.customWrite(StorageID(1))) {
        try program(drain(source(0), sink(1, behavior: .custom(code("combine"))))).normalized()
    }
    let p = PullBinding(SymbolID(0), "p")
    let external = Program(
        name: "external",
        parameters: [.pull(p)],
        body: drain(.reference(p.id), .endpoint(PushEndpoint(code("discard"), writes: [])))
    )
    #expect(throws: NormalizationError.unsupportedNetworkParameter(SymbolID(0))) { try external.normalized() }
}

@Test func SSAViewIdentityAndExplicitOverlapContractsDoNotFollowSyntaxEquality() throws {
    func region(_ key: String?) -> StorageRegion {
        StorageRegion(
            StorageID(0),
            mapping: code("{ $0 }"),
            view: ViewContract(
                key: key,
                selection: .wholeElements,
                coverage: .full,
                physicalAccess: .disjointElements
            )
        )
    }
    let read = PullExpression.endpoint(PullEndpoint(code("read"), reads: [region("first")]))
    let write = PushExpression.endpoint(PushEndpoint(
        code("write"),
        writes: [StorageWrite(region("second"), .overwrite)]
    ))
    #expect(throws: NormalizationError.unsupportedOverlap(StorageID(0))) { try program(drain(read, write)).normalized()
    }
    let contracted = Execution(
        backend: code(".sequential()"),
        accessSafety: .serial(.supplied("sequential")),
        overlapSafety: .supplied("caller establishes iteration-local update")
    )
    let result = try program(.terminal(.drain(source: read, destination: write, execution: contracted))).normalized()
    #expect(terminals(result.body).first?.reads.first?.version.generation == 0)
    let unknown = PullExpression.endpoint(PullEndpoint(code("read"), reads: [region(nil)]))
    let unknownWrite = PushExpression.endpoint(PushEndpoint(
        code("write"),
        writes: [StorageWrite(region(nil), .overwrite)]
    ))
    #expect(throws: NormalizationError.unsupportedOverlap(StorageID(0))) {
        try program(drain(unknown, unknownWrite)).normalized()
    }
}

@Test func SSAReductionDoesNotMistakeInnerSourceForSameIndexUpdate() {
    let input = PullExpression.segmentedReduce(
        source: source(0),
        offsets: code("offsets"),
        initial: code("0"),
        combining: code("add")
    )
    #expect(throws: NormalizationError.unsupportedOverlap(StorageID(0))) {
        try program(drain(input, sink(0))).normalized()
    }
}

@Test func SSAConditionalSinkToSameStorageAndDiscardAreNotSimultaneousWrites() throws {
    let q = PushBinding(SymbolID(0), "q")
    func input(_ other: PushExpression) -> Program {
        program(.varBinding(.push(q, sink(1)), body: .sequence([
            .conditional(condition: .swift(code("flag")), then: .assign(.push(q.id, other)), else: .sequence([])),
            drain(source(0), .reference(q.id)),
        ])))
    }
    let same = try input(sink(1)).normalized()
    let effects = try #require(terminals(same.body).first)
    #expect(Set(effects.writes.map(\.result)).count == 1)
    #expect(effects.writes.allSatisfy { $0.killsPrevious && !$0.conditional })
    let discard = PushExpression.endpoint(PushEndpoint(code("discard"), writes: []))
    let maybe = try input(discard).normalized()
    #expect(terminals(maybe.body).first?.writes.allSatisfy { !$0.killsPrevious && $0.conditional } == true)
    #expect(terminals(maybe.body).first?.reads.contains { $0.reason == .preservation } == true)
    #expect(throws: NormalizationError.multipleWrites(StorageID(1))) {
        try program(drain(source(0), .contrazip([sink(1), sink(1)]))).normalized()
    }
}

@Test func SSAOptionalTryCannotKillEntryContentsAfterSwallowedFailure() throws {
    let execution = Execution(backend: code("backend"), tryKind: .optional, accessSafety: .serial(.supplied("serial")))
    let result = try program(.terminal(.drain(source: source(0), destination: sink(1), execution: execution))).normalized()
    let effects = try #require(terminals(result.body).first)
    #expect(effects.writes.first?.conditional == true)
    #expect(effects.writes.first?.killsPrevious == false)
    #expect(effects.reads.contains { $0.reason == .preservation })
}

@Test func SSACompositionOrdersMaterializationUpdateAndPartialWrites() throws {
    let route = RoutingContract(
        key: "nodes",
        inBounds: .supplied("bounds"),
        injective: .supplied("unique"),
        coverage: .partial
    )
    let readNode = PullExpression.gather(source: source(1), shape: code("shape"), index: code("nodes"), routing: route)
    let writeNode = PushExpression.scatter(
        destination: sink(1),
        shape: code("shape"),
        index: code("nodes"),
        routing: route
    )
    let body = Statement.sequence([
        // Materialized producer, then same-index update using that producer.
        drain(source(0), sink(2)),
        drain(.zip([readNode, source(2)]), writeNode),
        // A later partial overwrite still preserves the other nodes.
        drain(source(0), writeNode),
        .check(code("validateResult()"), reads: [whole(1)]),
        drain(source(1), sink(2)),
    ])
    let result = try program(body).normalized()
    let effects = terminals(result.body)
    #expect(effects[1].reads.contains { $0.version == effects[0].writes.first?.result })
    #expect(effects[2].writes.first?.previous == effects[1].writes.first?.result)
    #expect(!effects[1].writes[0].killsPrevious && !effects[2].writes[0].killsPrevious)
    #expect(result.body.operations[4].dependencies
        .contains { $0.operation == result.body.operations[1].id && $0.kind == .anti })
}

@Test func SSAAssignmentUsesRHSBeforeFreshDefinitionAndPreservesTypeAnnotations() throws {
    let value = ValueBinding(SymbolID(7), "value", type: annotation("Element"))
    let result = try program(.varBinding(
        .value(value, .swift(code("initial"))),
        body: .sequence([
            .assign(.value(value.id, .swift(code("value + value.member", captures: ["value": value.id])))),
            .check(code("validate(value)", captures: ["value": value.id]), reads: []),
        ])
    )).normalized()
    guard case let .binding(.value(first, _)) = result.body.operations[0].kind,
          case let .binding(.value(second, .swift(rhs))) = result.body.operations[1].kind,
          case let .check(check, _) = result.body.operations[2].kind
    else {
        Issue.record("missing definitions")
        return
    }
    #expect(rhs.references.allSatisfy { $0.binding == first.id })
    #expect(check.references.first?.binding == second.id)
    #expect(second.type?.syntax.trimmedDescription == "Element")
    #expect(rhs.syntax.trimmedDescription == "value + value.member")
}

@Test func SSAPrinterIsDeterministicAndShowsStructuredResultsAndDependencies() throws {
    let first = try HandwrittenNetworks.conditionalOverwrite().normalized().prettyPrinted
    let second = try HandwrittenNetworks.conditionalOverwrite().normalized().prettyPrinted
    #expect(first == second)
    #expect(first.contains("normalized-program conditionalOverwrite"))
    #expect(first.contains("storage-results"))
    #expect(first.contains("<- then $1.v1, else $1.v0"))
    #expect(first.contains("read $1.v2 endpoint"))
    #expect(first.contains("depends: order @"))
    #expect(first.contains("kill: true conditional: false"))
}

@Test func SSANestedCaptureListDoesNotSnapshotTheEnclosingClosure() {
    let value = ValueBinding(SymbolID(0), "value")
    let closure = code(
        "{ x in let inner = { [saved = value] in saved }; return inner() * x }",
        captures: ["value": value.id]
    )
    #expect(throws: NormalizationError.unsupportedMutableCapture(value.id.symbol)) {
        try program(.varBinding(
            .value(value, .swift(code("1"))),
            body: drain(.map(source: source(0), transform: closure), sink(1))
        )).normalized()
    }
}

@Test func SSACaptureValidationStopsAtTheFragmentBoundary() throws {
    let value = ValueBinding(SymbolID(0), "value")
    let closure = code("{ value }")
    let visitor = NamedReferences(viewMode: .sourceAccurate)
    visitor.walk(closure.syntax)
    let occurrence = try #require(visitor.nodes.first)
    let expression = SwiftFragment(ExprSyntax(occurrence), references: [SwiftReference(occurrence, binding: value.id)])
    _ = try program(.varBinding(
        .value(value, .swift(code("1"))),
        body: .check(expression, reads: [])
    )).normalized()
}

@Test func SSAChunkReductionRetainsAlgorithmArgumentsAndExecution() throws {
    let count = ValueBinding(SymbolID(10), "count")
    let resource = StorageResource(StorageID(2), "scratch")
    let execution = Execution(
        backend: code("backend"),
        context: code("context"),
        awaits: true,
        tryKind: .propagate,
        accessSafety: .serial(.supplied("serial"))
    )
    let reduction = Reduction(
        source: source(0),
        initial: code("identity"),
        combining: code("combine"),
        output: sink(1, behavior: .initialize),
        scratch: Workspace(code("scratch"), regions: [whole(2)]),
        execution: execution,
        semantics: .unknown
    )
    let base = program(.sequence([]))
    let input = Program(
        name: "chunks",
        parameters: [.value(count)],
        storage: [base.storage[0], base.storage[1], resource],
        disjointStorage: base.disjointStorage,
        body: .terminal(.reduceChunks(reduction, chunkCount: code("count", captures: ["count": count.id])))
    )
    let result = try input.normalized()
    guard case let .terminal(.reduceChunks(r, chunks), effects) = result.body.operations[0].kind,
          case let .value(parameter) = result.parameters[0]
    else {
        Issue.record("lost chunk reduction")
        return
    }
    #expect(chunks.references.first?.binding == parameter.id)
    #expect(r.initial.syntax.trimmedDescription == "identity" && r.combining.syntax.trimmedDescription == "combine")
    #expect(r.execution.awaits && r.execution.tryKind == .propagate)
    #expect(r.execution.backend.syntax.trimmedDescription == "backend")
    #expect(r.execution.context?.syntax.trimmedDescription == "context")
    #expect(effects.writes.allSatisfy { $0.killsPrevious })
    #expect(!effects.reads.contains { $0.version.storage == StorageID(2) })
    if case .unknown = r.semantics {} else {
        Issue.record("inferred algebra")
    }
}
