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

private let source = PullExpression.endpoint(PullEndpoint(code("source"), reads: []))
private let sink = PushExpression.endpoint(PushEndpoint(code("discard"), writes: []))
private let serial = Execution(backend: code(".sequential()"))

private func bound(_ expression: PullExpression) -> Program {
    Program(
        name: "contract",
        parameters: [],
        body: .letBinding(.pull(PullBinding(SymbolID(0), "result"), expression), body: .sequence([]))
    )
}

@Test func storageProvenanceAndDisjointnessUseDeclaredIdentities() throws {
    let handle = ValueBinding(SymbolID(0), "buffer")
    let a = StorageID(0), b = StorageID(1), missing = StorageID(99)
    let resources = [
        StorageResource(a, "a", provenance: .borrowed(handle.id)),
        StorageResource(b, "scratch", provenance: .workspace(handle.id)),
    ]
    let program = Program(
        name: "storage",
        parameters: [.value(handle)],
        storage: resources,
        disjointStorage: [DisjointStorage(a, b, evidence: .supplied("entry range check"))],
        body: .sequence([])
    )
    try program.validateStructure()
    #expect(program.prettyPrinted.contains("borrowed %0"))
    #expect(program.prettyPrinted.contains("workspace %0"))
    #expect(program.prettyPrinted.contains("entry range check"))
    let unknown = Program(
        name: "unknown",
        parameters: [.value(handle)],
        storage: resources,
        disjointStorage: [DisjointStorage(a, missing, evidence: .unknown)],
        body: .sequence([])
    )
    #expect(throws: StructureError.unknownStorage(missing)) {
        try unknown.validateStructure()
    }
    let selfAlias = Program(
        name: "self",
        parameters: [.value(handle)],
        storage: resources,
        disjointStorage: [DisjointStorage(a, a, evidence: .supplied("invalid"))],
        body: .sequence([])
    )
    #expect(throws: StructureError.selfDisjointStorage(a)) {
        try selfAlias.validateStructure()
    }
    let unbound = Program(
        name: "unbound",
        parameters: [],
        storage: resources,
        body: .sequence([])
    )
    #expect(throws: StructureError.unboundSymbol(handle.id.symbol)) {
        try unbound.validateStructure()
    }
}

@Test func viewProviderReferencesAreValidatedAndUnknownFactsStayUnknown() throws {
    let missing = ValueID(99)
    let view = ViewContract(
        selection: .component("lane"),
        coverage: .partial,
        physicalAccess: .enclosingElement,
        retarget: code("provider", captures: ["provider": missing])
    )
    let storage = StorageID(0)
    let program = Program(
        name: "view",
        parameters: [],
        storage: [StorageResource(storage, "a")],
        body: .terminal(.drain(
            source: source,
            destination: .endpoint(PushEndpoint(code("lanes"), writes: [StorageWrite(StorageRegion(storage, view: view), .overwrite)])),
            execution: serial
        ))
    )
    #expect(throws: StructureError.unboundSymbol(missing.symbol)) { try program.validateStructure() }

    let unknown = StorageRegion(storage)
    #expect(unknown.view.coverage == .unknown)
    #expect(unknown.view.physicalAccess == .unknown)
    #expect(unknown.view.retarget == nil)
    if case .unknown = RoutingContract().injective {} else {
        Issue.record("invented injectivity")
    }
}

@Test func unknownReductionStillValidatesCombiningCaptures() throws {
    let missing = ValueID(99)
    let reduction = Reduction(
        source: source,
        initial: code("0"),
        combining: code("combine", captures: ["combine": missing]),
        output: sink,
        scratch: Workspace(code("scratch"), regions: []),
        execution: serial
    )
    let program = Program(name: "reduce", parameters: [], body: .terminal(.reduceTree(reduction)))
    #expect(throws: StructureError.unboundSymbol(missing.symbol)) { try program.validateStructure() }
}

@Test func identicalRouteSyntaxDoesNotInventIdentityOrCoverage() throws {
    let expression = PullExpression.gather(source: source, shape: code("shape"), index: code("{ $0 }"))
    let program = bound(expression)
    try program.validateStructure()
    #expect(program.prettyPrinted.contains("key: unknown"))
    #expect(program.prettyPrinted.contains("bounds: unknown"))
    #expect(program.prettyPrinted.contains("injectivity: unknown"))
    #expect(program.prettyPrinted.contains("coverage: unknown"))
    #expect(program.disjointStorage.isEmpty)
    #expect(RoutingContract(key: "route", injective: .supplied("unique targets")).coverage == .unknown)
}

@Test func customLogicalViewCapturesCannotEscapeLexicalScope() throws {
    let missing = ValueID(99)
    let id = StorageID(0)
    let view = ViewContract(selection: .custom(code("selection", captures: ["selection": missing])))
    let program = Program(
        name: "selection",
        parameters: [],
        storage: [StorageResource(id, "a")],
        body: .terminal(.drain(
            source: .endpoint(PullEndpoint(code("a.source"), reads: [StorageRegion(id, view: view)])),
            destination: sink,
            execution: serial
        ))
    )
    #expect(throws: StructureError.unboundSymbol(missing.symbol)) { try program.validateStructure() }
}

@Test func visibleCombiningBodiesDoNotImplyAnAlgebraContract() throws {
    for combining in [code("{ $0 + $1 }"), code("combine")] {
        let reduction = Reduction(
            source: source,
            initial: code("0"),
            combining: combining,
            output: sink,
            scratch: Workspace(code("scratch"), regions: []),
            execution: serial
        )
        guard case .unknown = reduction.semantics else {
            Issue.record("combining syntax must not infer an algebra contract"); continue
        }
        let program = Program(name: "unknown", parameters: [], body: .terminal(.reduceTree(reduction)))
        try program.validateStructure()
        #expect(program.prettyPrinted.contains("unknown"))
    }
}
