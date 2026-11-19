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

import Gangline
import GanglineSequential

/// Handwritten upstream-only mutation references; no automatic differentiation.
public enum WriteThriceReference {
    public enum InvalidInput: Error, Equatable {
        case nonpositiveCount
        case contributionCount
        case incrementCount
        case seedCount
        case destinationCount
    }

    /// The integer control: iota, ten histogram additions, then +1.
    /// Repeated destinations are safe because every drain uses Seq.
    public static func integer(_ count: Int) throws -> [Int] {
        guard count > 0 else { throw InvalidInput.nonpositiveCount }
        var result = [Int](repeating: 0, count: count)
        result.withUnsafeMutableBufferPointer { buffer in
            let shape = Shape<1>([count])
            let sink = Push<1, Never, Int>(into: buffer)
            let current = Pull<1, Never, Int>(from: UnsafeBufferPointer(buffer))
            let add = Push<1, Never, Int>(shape: shape) { i, value in
                sink.consume(current.produce(at: i) + value, at: i)
            }
            let iota = Pull<1, Never, Int>(shape: shape) { i in i[0] }
            sink.drain(from: iota, using: .sequential())
            scatter(into: add, shape: Shape<1>([10])) { j in
                Index([(j[0] * j[0]) % count])
            }.drain(from: fill(shape: Shape<1>([10]), repeating: 1), using: .sequential())
            add.drain(from: fill(shape: shape, repeating: 1), using: .sequential())
        }
        return result
    }

    public struct Residuals: Sendable {
        /// Routing owns a value-semantic snapshot; no pointer or old primal values.
        let routing: Routing
    }

    public struct ForwardResult: Sendable {
        public let output: [Double]
        public let residuals: Residuals
    }

    public struct Cotangents: Sendable, Equatable {
        public let x: [Double]
        public let contributions: [Double]
        public let increments: [Double]
    }

    /// Overwrite destination with x, scatter-add contributions, then add increments.
    /// Each call owns its destination; its three logical versions reuse one buffer.
    public static func primal(_ x: [Double], contributions: [Double], increments: [Double],
                              routing: Routing) throws -> [Double]
    {
        var result = [Double](repeating: 0, count: x.count)
        try primal(x, contributions: contributions, increments: increments, routing: routing, into: &result)
        return result
    }

    /// Reuses caller-owned initialized storage, overwriting all previous contents.
    /// Array value semantics preserve any shared input storage before the borrow.
    public static func primal(_ x: [Double], contributions: [Double], increments: [Double],
                              routing: Routing, into result: inout [Double]) throws
    {
        try routing.validate(x)
        guard contributions.count == routing.indices.count else { throw InvalidInput.contributionCount }
        guard increments.count == x.count else { throw InvalidInput.incrementCount }
        guard result.count == x.count else { throw InvalidInput.destinationCount }
        result.withUnsafeMutableBufferPointer { buffer in
            let sink = Push<1, Never, Double>(into: buffer)
            // Constructed BEFORE overwrite: this is a lazy read, not a snapshot.
            let current = Pull<1, Never, Double>(from: UnsafeBufferPointer(buffer))
            let add = Push<1, Never, Double>(shape: sink.shape) { i, value in
                sink.consume(current.produce(at: i) + value, at: i)
            }
            sink.drain(from: Pull(from: x), using: .sequential())
            scatter(into: add, shape: Shape<1>([contributions.count])) { j in
                Index([routing.indices[j[0]]])
            }.drain(from: Pull(from: contributions), using: .sequential())
            add.drain(from: Pull(from: increments), using: .sequential())
        }
    }

    /// Explicit augmented forward; these linear rules retain only routing/shapes.
    public static func forward(_ x: [Double], contributions: [Double], increments: [Double],
                               routing: Routing) throws -> ForwardResult
    {
        try ForwardResult(output: primal(x, contributions: contributions, increments: increments, routing: routing),
                          residuals: Residuals(routing: routing))
    }

    /// Handwritten reverse of add-increments, scatter-add, then overwrite.
    /// Additions pass the destination cotangent to the preceding version unchanged.
    /// Overwrite sends it to x, killing the initial destination's cotangent.
    /// Seeds/residuals are reusable; no aliasing borrowed storage crosses the split.
    public static func reverse(_ saved: Residuals, seed: [Double]) throws -> Cotangents {
        guard seed.count == saved.routing.count else { throw InvalidInput.seedCount }
        let increments = Array(Pull(from: seed), using: .sequential())
        let contributions = Array(gather(Pull(from: seed), shape: Shape<1>([saved.routing.indices.count])) { j in
            Index([saved.routing.indices[j[0]]])
        }, using: .sequential())
        let x = Array(Pull(from: seed), using: .sequential())
        return Cotangents(x: x, contributions: contributions, increments: increments)
    }
}
