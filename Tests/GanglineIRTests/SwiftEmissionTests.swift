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
import SwiftParser
import SwiftSyntax
import Testing

private func declaration(_ text: String) -> FunctionDeclSyntax {
    Parser.parse(source: text + " {}").statements.first!.item.as(FunctionDeclSyntax.self)!
}

private func emit(_ program: Program, _ signature: String) throws -> String {
    try program.normalized().swiftFunction(in: declaration(signature))
}

@Test func swiftEmissionRetainsFunctionContextAndLiveConstruction() throws {
    let text = try emit(HandwrittenNetworks.sharedProducer(), """
    @inline(__always)
    func sharedProducer(_ x: Buffer<1>, _ h: Buffer<1>, _ y0: Buffer<0>, _ y1: Buffer<0>,
                        _ scratch: Buffer<1>, p: Double, indices: [Int], shape: Shape<1>, gatheredShape: Shape<1>)
    """)
    #expect(text.contains("@inline(__always)"))
    #expect(text.contains("let __gangline0 = h.source"))
    #expect(text.contains("(h.sink).drain"))
    #expect(text.contains("(__gangline0).map"))
    #expect(!text.contains("StorageVersion"))
    #expect(!Parser.parse(source: text).hasError)
}

@Test func swiftEmissionRejectsUnavailableUpstreamCombinators() throws {
    #expect(throws: SwiftEmissionError.unsupportedCombinator("segmentedReduce is not available in upstream Gangline")) {
        try emit(HandwrittenNetworks.segmentedProducer(), """
        func segmentedProducer(_ input: Buffer<1>, _ replacement: Buffer<1>, _ first: Buffer<1>, _ second: Buffer<1>,
                               offsets: [Int], sourceCount: Int)
        """)
    }
}

@Test func swiftEmissionChecksItsFunctionBoundary() throws {
    let empty = Program(name: "empty", parameters: [], body: .sequence([]))
    #expect(throws: SwiftEmissionError.parameterMismatch) { try emit(empty, "func wrong(_ x: Int)") }
    #expect(throws: SwiftEmissionError.unsupportedReturnType) { try emit(empty, "func wrong() -> Int") }
    #expect(throws: SwiftEmissionError.unsupportedFunctionEffect("rethrows")) { try emit(empty, "func wrong() rethrows") }
}

private func joined() -> Program {
    let n = Network("joined")
    let input = n.buffer("input")
    let output = n.buffer("output")
    let alternate = n.buffer("alternate")
    let flag = n.parameter("flag")
    let biasIdentity: ValueBinding = n.local("bias")
    let bias = ValueBinding(biasIdentity.id, "bias", type: annotation("Double"))
    let frozen: PullBinding = n.local("frozen")
    let source: PullBinding = n.local("source")
    let sink: PushBinding = n.local("sink")
    let frozenCode = n.fragment("""
    { [saved = bias] value in
        let __gangline0 = value
        let member = Collision(value: 7.0)
        return __gangline0 + saved + member.value - 7.0
    }
    """, [bias])
    return n.program(.varBinding(.value(bias, .swift(code("1.0"))), body:
        .letBinding(.pull(frozen, .map(source: n.pull(input), transform: frozenCode)), body:
            .varBinding(.pull(source, n.pull(input)), body:
                .varBinding(.push(sink, n.push(output)), body: .sequence([
                    .assign(.value(bias.id, .swift(code("2.0")))),
                    .conditional(condition: .reference(flag.id), then: .sequence([
                        .check(n.fragment("try requireFirst(output, -9)", [output.binding]), reads: [n.whole(output)]),
                        .assign(.value(bias.id, .swift(code("3.0")))),
                        .assign(.pull(source.id, .reference(frozen.id))),
                        .assign(.push(sink.id, n.push(alternate))),
                    ]), else: .sequence([
                        .assign(.value(bias.id, .swift(code("4.0")))),
                        .assign(.pull(source.id, .map(source: n.pull(input), transform: code("{ $0 * 2 }")))),
                    ])),
                    .terminal(.drain(source: .map(source: .reference(source.id), transform:
                            n.fragment("{ [saved = bias] value in value + saved }", [bias])),
                        destination: .reference(sink.id), execution: n.execution)),
                ]))))))
}

private func genericJoined() -> Program {
    let base = joined()
    return Program(name: base.name, parameters: base.parameters + [.value(ValueBinding(ValueID(999), "marker"))],
                   storage: base.storage, disjointStorage: base.disjointStorage, body: base.body)
}

private func partial() -> Program {
    let n = Network("partial")
    let input = n.buffer("input")
    let output = n.buffer("output")
    let source = PullExpression.gather(source: n.pull(input), shape: code("Shape<1>([2])"),
                                       index: code("{ Index([$0[0]]) }"))
    return n.program(.terminal(.drain(source: source, destination:
        .scatter(destination: n.push(output), shape: code("Shape<1>([2])"),
                 index: code("{ Index([$0[0] * 2]) }"),
                 routing: RoutingContract(inBounds: .supplied("two slots"), injective: .supplied("even slots"), coverage: .partial)),
        execution: n.execution)))
}

private func checked() -> Program {
    let n = Network("checked")
    let input = n.buffer("input")
    let output = n.buffer("output")
    let flag = n.parameter("flag")
    let expected = n.parameter("expected")
    let expectedAfter = n.parameter("expectedAfter")
    return n.program(.sequence([
        .check(n.fragment("try requireFirst(output, expected)", [output.binding, expected]), reads: [n.whole(output)]),
        .conditional(condition: .reference(flag.id), then: .sequence([
            .check(n.fragment("try requireFirst(input, 1)", [input.binding]), reads: [n.whole(input)]),
            .terminal(.drain(source: n.pull(input), destination: n.push(output), execution: n.execution)),
        ]), else: .sequence([])),
        .check(n.fragment("try requireFirst(output, expectedAfter)", [output.binding, expectedAfter]), reads: [n.whole(output)]),
    ]))
}

private func terminalEffects(tryKind: TryKind, asynchronous: Bool = false) -> Program {
    let n = Network("terminalEffects")
    let input = n.buffer("input")
    let output = n.buffer("output")
    let execution = Execution(backend: code(asynchronous ? ".parallel()" : ".sequential()"),
                              context: code(asynchronous ? "MulticoreContext(maximumTaskCount: 3)" : "()"),
                              awaits: asynchronous, tryKind: tryKind,
                              accessSafety: .independent(.supplied("distinct full element reads and writes")))
    let source = PullExpression.endpoint(PullEndpoint(n.fragment("input.throwingSource", [input.binding]), reads: [n.whole(input)]))
    let sink = PushExpression.endpoint(PushEndpoint(n.fragment("output.throwingSink", [output.binding]),
                                                    writes: [StorageWrite(n.whole(output), .overwrite)]))
    return n.program(.terminal(.drain(source: source, destination: sink, execution: execution)))
}

private func backendFailure() -> Program {
    let n = Network("backendFailure")
    let input = n.buffer("input")
    let output = n.buffer("output")
    let fail = n.parameter("fail")
    let execution = Execution(backend: code("Fallible<BackendErrors<BackendFault>>()"), context: n.fragment("FailingContext(shouldFail: fail)", [fail]), awaits: true, tryKind: .propagate,
                              accessSafety: .serial(.supplied("serial reference backend")))
    return n.program(.terminal(.drain(source: n.pull(input), destination: n.push(output), execution: execution)))
}

private func combinators() -> Program {
    let n = Network("combinators")
    let a = n.buffer("a")
    let b = n.buffer("b")
    let c = n.buffer("c")
    let left = n.buffer("left")
    let right = n.buffer("right")
    let third = n.buffer("third")
    let pairs = PullExpression.zip([n.pull(a), n.pull(b)])
    let triple = PullExpression.zip([n.pull(a), n.pull(b), n.pull(c)])
    let destinations = PushExpression.contrazip([n.push(left), n.push(right), n.push(third)])
    let auxiliary = PushExpression.contramap(destination: destinations, auxiliary: [n.pull(b), n.pull(c)],
                                             transform: code("{ incoming, b, c in (incoming + b, incoming + c, incoming) }"))
    return n.program(.sequence([
        .terminal(.drain(source: .map(source: triple, transform: code("{ a, b, c in a + b + c }")),
                         destination: auxiliary, execution: n.execution)),
        .terminal(.drain(source: pairs,
                         destination: .contrazip([n.push(left), n.push(right)]), execution: n.execution)),
        .terminal(.drain(source: n.pull(a), destination:
            .contramap(destination: n.push(left), auxiliary: [n.pull(b)], transform: code("{ a, b in a + b }")), execution: n.execution)),
        .terminal(.drain(source: n.pull(c), destination:
            .contramap(destination: n.push(right), auxiliary: [], transform: code("{ -$0 }")), execution: n.execution)),
    ]))
}

@Test func swiftEmissionUsesExactReferencesAndImmutableJoins() throws {
    let text = try emit(joined(), """
    func joined(_ input: Buffer<1>, _ output: Buffer<1>, _ alternate: Buffer<1>, flag: Bool) throws(CheckFailure)
    """)
    #expect(text.contains("let __gangline0 = value")) // The user's closure local stays intact.
    #expect(text.contains("member.value"))
    #expect(text.contains("[saved = __gangline"))
    #expect(!text.contains("var "))
    #expect(text.components(separatedBy: "if flag").count == 2)
    #expect(text.contains("throws(CheckFailure) in"))
    #expect(!Parser.parse(source: text).hasError)
}

/// Export actual emitter output; the companion script compiles/runs it in a
/// separate package that depends only on upstream Gangline, never on this IR.
@Test func swiftEmissionInspectionFixtures() throws {
    guard let directory = ProcessInfo.processInfo.environment["GANGLINE_EMITTED_DIRECTORY"] else { return }
    let url = URL(fileURLWithPath: directory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let sharedSignature = """
    func sharedProducer(_ x: Buffer<1>, _ h: Buffer<1>, _ y0: Buffer<0>, _ y1: Buffer<0>,
                        _ scratch: Buffer<1>, p: Double, indices: [Int], shape: Shape<1>, gatheredShape: Shape<1>)
    """
    let cases: [(String, Program, String)] = [
        ("sharedProducer", HandwrittenNetworks.sharedProducer(), sharedSignature),
        ("sharedChunks", HandwrittenNetworks.sharedProducer(chunkCount: 3), sharedSignature.replacingOccurrences(of: "func sharedProducer", with: "func sharedChunks")),
        ("writeThrice", HandwrittenNetworks.writeThrice(), """
        func writeThrice(_ x: Buffer<1>, _ contributions: Buffer<1>, _ increments: Buffer<1>, _ output: Buffer<1>,
                        indices: [Int], shape: Shape<1>, contributionShape: Shape<1>)
        """),
        ("conditionalOverwrite", HandwrittenNetworks.conditionalOverwrite(), """
        func conditionalOverwrite(_ input: Buffer<1>, _ x: Buffer<1>, _ output: Buffer<1>, flag: Bool)
        """),
        ("joined", joined(), """
        func joined(_ input: Buffer<1>, _ output: Buffer<1>, _ alternate: Buffer<1>, flag: Bool) throws(CheckFailure)
        """),
        ("joinedAsync", genericJoined(), """
        func joinedAsync<T>(_ input: Buffer<1>, _ output: Buffer<1>, _ alternate: Buffer<1>, flag: Bool, marker: T) async throws(CheckFailure) where T: Sendable
        """),
        ("throwingCopy", terminalEffects(tryKind: .propagate), "func throwingCopy(_ input: Buffer<1>, _ output: Buffer<1>) throws(CheckFailure)"),
        ("optionalCopy", terminalEffects(tryKind: .optional), "func optionalCopy(_ input: Buffer<1>, _ output: Buffer<1>)"),
        ("forcedCopy", terminalEffects(tryKind: .forced), "func forcedCopy(_ input: Buffer<1>, _ output: Buffer<1>)"),
        ("parallelCopy", terminalEffects(tryKind: .propagate, asynchronous: true), "func parallelCopy(_ input: Buffer<1>, _ output: Buffer<1>) async throws(CheckFailure)"),
        ("backendFailure", backendFailure(), "func backendFailure(_ input: Buffer<1>, _ output: Buffer<1>, fail: Bool) async throws(BackendFault)"),
        ("combinators", combinators(), "func combinators(_ a: Buffer<1>, _ b: Buffer<1>, _ c: Buffer<1>, _ left: Buffer<1>, _ right: Buffer<1>, _ third: Buffer<1>)"),
        ("partial", partial(), "func partial(_ input: Buffer<1>, _ output: Buffer<1>)"),
        ("checked", checked(), """
        func checked(_ input: Buffer<1>, _ output: Buffer<1>, flag: Bool, expected: Double, expectedAfter: Double) throws(CheckFailure)
        """),
    ]
    let environment = ProcessInfo.processInfo.environment
    let dependency = environment["GANGLINE_PATH"].map { path in
        let absolute = URL(fileURLWithPath: path).standardizedFileURL.path
        return ".package(name: \"swift-gangline\", path: \(String(reflecting: absolute)))"
    } ?? #".package(url: "https://github.com/dataparallel-swift/swift-gangline.git", exact: "0.1.0")"#
    let revision = environment["GANGLINE_EMITTED_REVISION"] ?? "unrecorded (use scripts/check-primal-emission.sh)"
    let manifest = """
    // swift-tools-version: 6.2
    import PackageDescription
    let package = Package(name: "EmittedPrimals", platforms: [.macOS("26.0")], dependencies: [
        \(dependency)
    ], targets: [.executableTarget(name: "PrimalChecks", dependencies: [
        .product(name: "Gangline", package: "swift-gangline"),
        .product(name: "GanglineSequential", package: "swift-gangline"),
        .product(name: "GanglineMulticore", package: "swift-gangline")
    ])], swiftLanguageModes: [.v6])
    """
    let root = url.deletingLastPathComponent().deletingLastPathComponent()
    try manifest.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
    let support = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("EmittedPrimalSupport")
    for filename in ["Runtime", "Runner"] {
        let source = try String(contentsOf: support.appendingPathComponent(filename + ".swift.txt"), encoding: .utf8)
        try source.write(to: url.appendingPathComponent(filename + ".swift"), atomically: true, encoding: .utf8)
    }
    for (name, program, signature) in cases {
        let text = try emit(program, signature)
        #expect(!Parser.parse(source: text).hasError)
        try ("// Generated primal; upstream: " + revision + "\nimport Foundation\nimport Gangline\nimport GanglineSequential\nimport GanglineMulticore\n\n" + text)
            .write(to: url.appendingPathComponent(name + ".swift"), atomically: true, encoding: .utf8)
        try program.normalized().prettyPrinted.write(to: root.appendingPathComponent(name + ".ssa.txt"), atomically: true, encoding: .utf8)
    }
}
