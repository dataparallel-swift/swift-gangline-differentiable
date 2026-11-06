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
@_exported import GanglineCore

struct Unsupported: Error, CustomStringConvertible { let description: String }

/// Capture runs synchronously in one host task; no numerical closure is invoked.
public final class Network: @unchecked Sendable {
    @TaskLocal static var active: Network?
    struct Port { let address: UInt; let bytes: Int; let name: String }
    struct Node { let expression: String; let reads: Set<String> }
    struct Drain { let source: Int; let sink: String; let destination: String }
    var ports: [Port] = []
    var nodes: [Node] = []
    var drains: [Drain] = []
    public private(set) var unsupported: [String] = []

    public init() {}

    public func register<Element>(_ buffer: UnsafeBufferPointer<Element>, name: String) {
        let address = UInt(bitPattern: buffer.baseAddress!)
        let bytes = buffer.count * MemoryLayout<Element>.stride
        precondition(!ports.contains { max(address, $0.address) < min(address + UInt(bytes), $0.address + UInt($0.bytes)) },
                     "ports must be disjoint in this spike")
        ports.append(Port(address: address, bytes: bytes, name: name))
    }

    public func capture(_ body: () -> Void) {
        Self.$active.withValue(self, operation: body)
    }

    func port<Element>(_ buffer: UnsafeBufferPointer<Element>) -> String {
        // Exact whole-buffer registration only; views/alias inference are outside
        // this compatibility experiment, unlike the earlier network probe.
        let matches = ports.filter { $0.address == UInt(bitPattern: buffer.baseAddress!)
            && $0.bytes == buffer.count * MemoryLayout<Element>.stride
        }
        precondition(matches.count == 1, "unregistered or partial endpoint")
        return matches[0].name
    }

    func append(_ expression: String, reads: Set<String>) -> Int {
        nodes.append(Node(expression: expression, reads: reads))
        return nodes.count - 1
    }

    func scalar(_ source: String?) -> String {
        guard let source else {
            unsupported.append("missing scalar syntax: run source preparation or supply an explicit descriptor")
            return "{ fatalError() }"
        }
        return source
    }

    public func emit(header: String, prefix: String) throws -> String {
        guard unsupported.isEmpty else { throw Unsupported(description: unsupported.joined(separator: "; ")) }
        var lines = [prefix, header.replacingOccurrences(of: "func kernel(", with: "func generated("), "{"]
        // Nodes retain expression sharing; their Pull values still read mutable
        // storage at drain time. Versions describe executed reads, not snapshots.
        for (id, node) in nodes.enumerated() {
            lines.append("    let n\(id) = \(node.expression)")
        }
        var versions = Dictionary(uniqueKeysWithValues: ports.map { ($0.name, 0) })
        var writers: [String: Int] = [:]
        var readers: [String: Set<Int>] = [:]
        for (id, drain) in drains.enumerated() {
            let reads = nodes[drain.source].reads
            guard !reads.contains(drain.destination) else {
                throw Unsupported(description: "within-drain alias unsupported")
            }
            var dependencies = Set((reads.union([drain.destination])).compactMap { writers[$0] })
            dependencies.formUnion(readers[drain.destination, default: []])
            let inputs = reads.sorted().map { "\($0)@\(versions[$0]!)" }.joined(separator: ", ")
            versions[drain.destination, default: 0] += 1
            lines.append("    // d\(id): \(inputs) -> \(drain.destination)@\(versions[drain.destination]!); ordered after \(dependencies.sorted())")
            lines.append("    \(drain.sink).drain(from: n\(drain.source), using: .sequential())")
            for port in reads {
                readers[port, default: []].insert(id)
            }
            readers[drain.destination] = []
            writers[drain.destination] = id
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }
}

func shapeText<let Rank: Int>(_ shape: Shape<Rank>) -> String {
    "Shape<\(Rank)>([\((0 ..< Rank).map { String(shape.extent[$0]) }.joined(separator: ", "))])"
}

public struct Pull<let Rank: Int, Failure: Error, Element>: Sendable {
    public let shape: Shape<Rank>
    let network: Network
    let id: Int

    init(shape: Shape<Rank>, network: Network, id: Int) {
        self.shape = shape
        self.network = network
        self.id = id
    }

    public init(shape: Shape<Rank>, from buffer: UnsafeBufferPointer<Element>) {
        precondition(buffer.count == shape.size)
        let network = Network.active!
        self.shape = shape
        self.network = network
        let port = network.port(buffer)
        id = network.append("Pull<\(Rank), \(String(reflecting: Failure.self)), \(String(reflecting: Element.self))>(shape: \(shapeText(shape)), from: UnsafeBufferPointer(start: \(port).baseAddress, count: \(port).count))", reads: [port])
    }

    public func map<Result>(_ transform: @Sendable @escaping (Element) throws(Failure) -> Result,
                            captureSource: String? = nil) -> Pull<Rank, Failure, Result>
    {
        _ = transform // Type checked, deliberately never invoked by capture.
        let scalar = network.scalar(captureSource)
        return Pull<Rank, Failure, Result>(shape: shape, network: network,
                                           id: network.append("n\(id).map(\(scalar))", reads: network.nodes[id].reads))
    }
}

/// Match upstream inference of Never for buffer-backed endpoints.
public extension Pull where Failure == Never {
    init(shape: Shape<Rank>, from buffer: UnsafeBufferPointer<Element>) {
        precondition(buffer.count == shape.size)
        let network = Network.active!
        self.init(shape: shape, network: network,
                  id: network.append("Pull<\(Rank), Never, \(String(reflecting: Element.self))>(shape: \(shapeText(shape)), from: UnsafeBufferPointer(start: \(network.port(buffer)).baseAddress, count: \(network.port(buffer)).count))",
                                     reads: [network.port(buffer)]))
    }
}

public struct Push<let Rank: Int, Failure: Error, Element>: Sendable {
    public let shape: Shape<Rank>
    let network: Network
    let expression: String
    let destination: String

    init(shape: Shape<Rank>, network: Network, expression: String, destination: String) {
        self.shape = shape
        self.network = network
        self.expression = expression
        self.destination = destination
    }

    public init(shape: Shape<Rank>, into buffer: UnsafeMutableBufferPointer<Element>) {
        precondition(buffer.count == shape.size)
        let network = Network.active!
        let port = network.port(UnsafeBufferPointer(buffer))
        self.init(shape: shape, network: network,
                  expression: "Push<\(Rank), \(String(reflecting: Failure.self)), \(String(reflecting: Element.self))>(shape: \(shapeText(shape)), into: \(port))",
                  destination: port)
    }

    public func contramap<Input>(_ transform: @Sendable @escaping (Input) throws(Failure) -> Element,
                                 captureSource: String? = nil) -> Push<Rank, Failure, Input>
    {
        _ = transform
        return Push<Rank, Failure, Input>(shape: shape, network: network,
                                          expression: "\(expression).contramap(\(network.scalar(captureSource)))", destination: destination)
    }

    public func drain<B: SynchronousBackend>(from pull: Pull<Rank, Failure, Element>,
                                             using _: B, with _: B.Context = B.defaultContext) throws(B.Failure)
        where B.BodyFailure == Failure
    {
        precondition(network === pull.network && shape == pull.shape)
        network.drains.append(Network.Drain(source: pull.id, sink: expression, destination: destination))
    }
}

public func gather<let SourceRank: Int, let OutputRank: Int, Failure: Error, Element>(
    _ source: Pull<SourceRank, Failure, Element>, shape: Shape<OutputRank>,
    index: @Sendable @escaping (Index<OutputRank>) throws(Failure) -> Index<SourceRank>,
    captureSource: String? = nil
) -> Pull<OutputRank, Failure, Element> {
    _ = index
    let network = source.network
    return Pull(shape: shape, network: network,
                id: network.append("gather(n\(source.id), shape: \(shapeText(shape)), index: \(network.scalar(captureSource)))",
                                   reads: network.nodes[source.id].reads))
}

public func scatter<let SourceRank: Int, let DestinationRank: Int, Failure: Error, Element>(
    into destination: Push<DestinationRank, Failure, Element>, shape: Shape<SourceRank>,
    index: @Sendable @escaping (Index<SourceRank>) throws(Failure) -> Index<DestinationRank>?,
    captureSource: String? = nil
) -> Push<SourceRank, Failure, Element> {
    _ = index
    return Push(shape: shape, network: destination.network,
                expression: "scatter(into: \(destination.expression), shape: \(shapeText(shape)), index: \(destination.network.scalar(captureSource)))",
                destination: destination.destination)
}
