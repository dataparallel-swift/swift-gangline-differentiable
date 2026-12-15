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

private struct CaptureFailure: Error, CustomStringConvertible {
    let description: String
}

private func require(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw CaptureFailure(description: message)
    }
}

public extension Network {
    func emitSwift() throws -> String {
        // The emitted function is deliberately generic over capture contents,
        // not a handwritten fixture implementation. This probe uses fixed extents.
        for b in buffers {
            try require(b.name.range(of: "^[a-z][a-zA-Z0-9_]*$", options: .regularExpression) != nil,
                        "unsupported buffer name")
        }
        func inspect(_ id: Int) throws -> (count: Int, reads: [View]) {
            switch sources[id] {
            case let .read(v): return (v.count, [v])
            case let .generate(count, _): return (count, [])
            case let .map(upstream, _): return try inspect(upstream)
            case let .gather(upstream, route):
                let info = try inspect(upstream)
                try require(route.allSatisfy { $0 >= 0 && $0 < info.count }, "gather route out of bounds")
                return (route.count, info.reads)
            }
        }
        func overlap(_ a: View, _ b: View) -> Bool {
            a.storage == b.storage && max(a.offset, b.offset) < min(a.offset + a.count, b.offset + b.count)
        }
        var versions = [Int](repeating: 0, count: buffers.count)
        var writers: [Int: Int] = [:]
        var readers = [Set<Int>](repeating: [], count: buffers.count)
        var graph: [String] = []
        for (i, d) in drains.enumerated() {
            let info = try inspect(d.source)
            let sink = d.sink
            let v = sink.view
            let writes = sink.policy == .discard ? [] : [v]
            try require(info.count == (sink.route?.count ?? v.count), "source/sink shape mismatch")
            if let route = sink.route {
                let present = route.compactMap { $0 }
                try require(present.allSatisfy { $0 >= 0 && $0 < v.count }, "scatter route out of bounds")
                try require(sink.policy == .add || Set(present).count == present.count,
                            "repeated overwrite destinations unsupported")
            }
            try require(!info.reads.contains { r in writes.contains { overlap(r, $0) } },
                        "overlapping source/destination within a drain unsupported")
            let readStorage = Set(info.reads.map(\.storage))
            var deps = Set((info.reads + writes).compactMap { writers[$0.storage] })
            for w in writes {
                deps.formUnion(readers[w.storage])
            }
            let inputs = readStorage.sorted().map { "\(buffers[$0].name)@\(versions[$0])" }
            var destination = "discard"
            if !writes.isEmpty {
                let previous = versions[v.storage]
                versions[v.storage] += 1
                destination = "\(buffers[v.storage].name)@\(versions[v.storage]) (\(sink.policy), previous=\(previous))"
            }
            graph.append("// d\(i): \(inputs.isEmpty ? "generated" : inputs.joined(separator: ", ")) -> \(destination); ordered after \(deps.sorted())")
            for r in readStorage {
                readers[r].insert(i)
            }
            for w in writes {
                writers[w.storage] = i
                readers[w.storage].removeAll()
            }
        }

        func region(_ v: View) -> String {
            let name = buffers[v.storage].name
            return "UnsafeMutableBufferPointer(start: \(name)Store.buffer.baseAddress.map { $0.advanced(by: \(v.offset)) }, count: \(v.count))"
        }
        var routes: [String] = []
        func routeName(_ indices: [Int?], optional: Bool) -> String {
            let name = "route\(routes.count)"
            let values = indices.map { $0.map(String.init) ?? "nil" }.joined(separator: ", ")
            routes.append("    let \(name): [Int\(optional ? "?" : "")] = [\(values)]")
            return name
        }
        func symbol(_ name: String) throws -> String {
            // Named providers are trusted to have the declared pure behavior.
            try require(name.range(of: "^[A-Za-z_][A-Za-z0-9_]*(\\.[A-Za-z_][A-Za-z0-9_]*)*$",
                                   options: .regularExpression) != nil, "invalid scalar symbol")
            return name
        }
        func expression(_ id: Int) throws -> String {
            switch sources[id] {
            case let .read(v): return "Pull(from: UnsafeBufferPointer(\(region(v))))"
            case let .generate(count, name):
                return try "Pull(shape: Shape<1>([\(count)])) { i in \(symbol(name))(i[0]) }"
            case let .map(upstream, name):
                return try "(\(expression(upstream))).map { \(symbol(name))($0) }"
            case let .gather(upstream, indices):
                let route = routeName(indices.map(Optional.some), optional: false)
                return try "gather(\(expression(upstream)), shape: Shape<1>([\(indices.count)])) { i in Index([\(route)[i[0]]]) }"
            }
        }
        var statements: [String] = []
        for (i, drain) in drains.enumerated() {
            let sink = drain.sink
            let v = sink.view
            statements.append("    // d\(i)")
            try statements.append("    let source\(i) = \(expression(drain.source))")
            var target = switch sink.policy {
            case .overwrite: "Push<1, Never, Real>(into: \(region(v)))"
            case .add:
                "Push<1, Never, Real>(shape: Shape<1>([\(v.count)])) { i, value in \(buffers[v.storage].name)Store.buffer[i[0] + \(v.offset)] += value }"
            case .discard:
                "Push<1, Never, Real>(shape: Shape<1>([\(v.count)])) { _, _ in }"
            }
            if let indices = sink.route {
                let route = routeName(indices, optional: true)
                target = "scatter(into: \(target), shape: Shape<1>([\(indices.count)])) { i in \(route)[i[0]].map { Index([$0]) } }"
            }
            statements.append("    let sink\(i) = \(target)")
            statements.append("    sink\(i).drain(from: source\(i), using: .sequential())")
        }
        let params = buffers.map { "_ \($0.name): UnsafeMutableBufferPointer<Real>" }.joined(separator: ", ")
        let checks = buffers.map { "    precondition(\($0.name).count == \($0.count))" }
        let bound = buffers.map { "    let \($0.name)Store = BoundStorage(buffer: \($0.name))" }
        return """
        // Generated by the Gangline integration probe. Do not edit.
        import Gangline
        import GanglineSequential
        import KernelSupport

        \(graph.joined(separator: "\n"))

        private struct BoundStorage: @unchecked Sendable {
            let buffer: UnsafeMutableBufferPointer<Real>
        }

        func generated(\(params)) {
        \((checks + bound + routes + statements).joined(separator: "\n"))
        }

        """
    }
}
