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

/// Capture-only code. No Gangline imports, numerical buffers or element execution.
struct UnaryFunction {
    let symbol: String
    init(_ symbol: String, reference _: (Double) -> Double) {
        self.symbol = symbol
    }

    static let twice = Self("ScalarFunctions.twice", reference: ScalarFunctions.twice)
    static let plusOne = Self("ScalarFunctions.plusOne", reference: ScalarFunctions.plusOne)
}

struct IndexFunction {
    let symbol: String
    init(_ symbol: String, reference _: (Int) -> Double) {
        self.symbol = symbol
    }

    static let iota = Self("ScalarFunctions.iota", reference: ScalarFunctions.iota)
    static let zero = Self("ScalarFunctions.zero", reference: ScalarFunctions.zero)
}

struct View: Codable, Equatable {
    let owner: UUID
    let storage: String
    let offset: Int
    let count: Int
}

struct Buffer: Codable {
    let name: String
    let count: Int
}

struct SourceRecord: Codable {
    let id: Int
    let kind: String
    let count: Int
    var view: View? = nil
    var function: String? = nil
    var upstream: Int? = nil
    var route: [Int]? = nil
}

struct Sink: Codable {
    let kind: String
    let view: View
    var route: [Int?]? = nil

    static func overwrite(_ view: View) -> Self {
        Self(kind: "overwrite", view: view)
    }

    static func add(_ view: View) -> Self {
        Self(kind: "add", view: view)
    }

    static func discard(_ view: View) -> Self {
        Self(kind: "discard", view: view)
    }

    func scatter(_ route: [Int?]) -> Self {
        Self(kind: kind, view: view, route: route)
    }
}

struct Drain: Codable {
    let owner: UUID
    let source: Int
    let sink: Sink
}

struct Declaration: Codable {
    let owner: UUID
    let buffers: [Buffer]
    let nodes: [SourceRecord]
    let drains: [Drain]
}

final class Program {
    let owner = UUID()
    private(set) var buffers: [Buffer] = []
    private var nextID = 0
    private(set) var nodes: [SourceRecord] = []
    private var recorded: Set<Int> = []
    private(set) var drains: [Drain] = []

    func identity() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    func external(_ name: String, count: Int) -> View {
        precondition(count >= 0 && !buffers.contains { $0.name == name })
        buffers.append(Buffer(name: name, count: count))
        return View(owner: owner, storage: name, offset: 0, count: count)
    }

    func view(_ buffer: View, offset: Int, count: Int) -> View {
        precondition(buffer.owner == owner)
        precondition(offset >= 0 && count >= 0 && offset + count <= buffer.count)
        return View(owner: owner, storage: buffer.storage, offset: buffer.offset + offset, count: count)
    }

    func append(_ node: SourceRecord) {
        if recorded.insert(node.id).inserted {
            nodes.append(node)
        }
    }

    func record(_ statement: Drain) {
        precondition(statement.owner == owner && statement.sink.view.owner == owner)
        drains.append(statement)
    }

    func record(@DrainBuilder _ body: () -> [Drain]) {
        let statements = body()
        precondition(statements.allSatisfy { $0.owner == owner && $0.sink.view.owner == owner })
        drains += statements
    }

    var declaration: Declaration {
        Declaration(owner: owner, buffers: buffers, nodes: nodes, drains: drains)
    }
}

/// Option A: children remain concrete Swift values. Reusing a value preserves its
/// declaration identity; a new combinator call gets a new identity. IDs are local
/// to one Program. This spike's source vocabulary is rank-one Double only.
protocol SourceExpression {
    var program: Program { get }
    var id: Int { get }
    var count: Int { get }
    func lower()
}

extension SourceExpression {
    func map(_ function: UnaryFunction) -> MapSource<Self> {
        MapSource(upstream: self, function: function, id: program.identity())
    }

    func gather(_ route: [Int]) -> GatherSource<Self> {
        GatherSource(upstream: self, route: route, id: program.identity())
    }

    func into(_ sink: Sink) -> Drain {
        lower()
        return Drain(owner: program.owner, source: id, sink: sink)
    }
}

struct ReadSource: SourceExpression {
    let program: Program
    let view: View
    let id: Int
    var count: Int {
        view.count
    }

    init(_ view: View, in program: Program) {
        precondition(view.owner == program.owner)
        self.program = program
        self.view = view
        self.id = program.identity()
    }

    func lower() {
        program.append(SourceRecord(id: id, kind: "read", count: count, view: view))
    }
}

struct GenerateSource: SourceExpression {
    let program: Program
    let count: Int
    let function: IndexFunction
    let id: Int
    init(_ count: Int, _ function: IndexFunction, in program: Program) {
        self.program = program
        self.count = count
        self.function = function
        self.id = program.identity()
    }

    func lower() {
        program.append(SourceRecord(id: id, kind: "generate", count: count, function: function.symbol))
    }
}

struct MapSource<Upstream: SourceExpression>: SourceExpression {
    let upstream: Upstream
    let function: UnaryFunction
    let id: Int
    var program: Program {
        upstream.program
    }

    var count: Int {
        upstream.count
    }

    func lower() {
        upstream.lower()
        program.append(SourceRecord(id: id, kind: "map", count: count,
                                    function: function.symbol, upstream: upstream.id))
    }
}

struct GatherSource<Upstream: SourceExpression>: SourceExpression {
    let upstream: Upstream
    let route: [Int]
    let id: Int
    var program: Program {
        upstream.program
    }

    var count: Int {
        route.count
    }

    func lower() {
        upstream.lower()
        program.append(SourceRecord(id: id, kind: "gather", count: count,
                                    upstream: upstream.id, route: route))
    }
}

/// Option B: constructors immediately record nodes, returning small handles.
/// SourceHandle is the single carrier for this deliberately homogeneous fragment.
struct SourceHandle {
    let program: Program
    let id: Int
    let count: Int

    static func read(_ view: View, in program: Program) -> Self {
        precondition(view.owner == program.owner)
        return make(in: program, count: view.count, kind: "read", view: view)
    }

    static func generate(_ count: Int, _ function: IndexFunction, in program: Program) -> Self {
        make(in: program, count: count, kind: "generate", function: function.symbol)
    }

    private static func make(in program: Program, count: Int, kind: String,
                             view: View? = nil, function: String? = nil,
                             upstream: Int? = nil, route: [Int]? = nil) -> Self
    {
        let id = program.identity()
        program.append(SourceRecord(id: id, kind: kind, count: count, view: view,
                                    function: function, upstream: upstream, route: route))
        return Self(program: program, id: id, count: count)
    }

    func map(_ function: UnaryFunction) -> Self {
        Self.make(in: program, count: count, kind: "map", function: function.symbol, upstream: id)
    }

    func gather(_ route: [Int]) -> Self {
        Self.make(in: program, count: route.count, kind: "gather", upstream: id, route: route)
    }

    func into(_ sink: Sink) -> Drain {
        Drain(owner: program.owner, source: id, sink: sink)
    }
}

/// Orthogonal syntax adapter: folds statements, not numeric evaluation. Host
/// control flow is executed during capture; it is not represented as graph control.
@resultBuilder
struct DrainBuilder {
    static func buildExpression(_ drain: Drain) -> [Drain] {
        [drain]
    }

    static func buildBlock(_ parts: [Drain]...) -> [Drain] {
        parts.flatMap { $0 }
    }

    static func buildEither(first: [Drain]) -> [Drain] {
        first
    }

    static func buildEither(second: [Drain]) -> [Drain] {
        second
    }

    static func buildArray(_ parts: [[Drain]]) -> [Drain] {
        parts.flatMap { $0 }
    }
}
