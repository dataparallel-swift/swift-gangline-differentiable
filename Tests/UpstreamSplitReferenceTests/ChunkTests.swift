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
import Testing
import UpstreamSplitReference

private func chunkClose(_ a: Double, _ b: Double, tolerance: Double = 1e-10,
                        sourceLocation: SourceLocation = #_sourceLocation)
{
    #expect(abs(a - b) <= tolerance * max(1, abs(b)), sourceLocation: sourceLocation)
}

@Test func chunkSplitMatchesIndependentOracleAndMatchedChunkControl() throws {
    var cases: [([Double], Double, [Int])] = [
        ([], 0.8, []), ([0.2], -0.7, []), ([0.2], 0, [0, 0, 0]),
        ([0.2, -0.7, 1.4], 0.8, [2, 0, 2]),
        ([-1.2, 0.4, 0.1, 2], -0.3, [1, 1, 1]),
        ([0.2, -0.7, 1.4], 0.8, [2, 0, 1, 2, 2]),
    ]
    for n in [17, 31, 65, 1024] {
        cases.append(((0 ..< n).map { Double($0 % 37) / 37 - 0.5 }, 0.8, (0 ..< n + 3).map { $0 % (n / 2) }))
    }
    for (x, p, indices) in cases {
        let routing = try Routing(count: x.count, indices: indices)
        let values = x.map { sin(p * $0) }
        let plain = try chunkPrimal(x, p: p, routing: routing)
        let f = try chunkAugmentedForward(x, p: p, routing: routing)
        let control = try swiftChunkAugmentedForward(x, p: p, routing: routing)
        chunkClose(plain.sumSquares, values.reduce(0) { $0 + $1 * $1 })
        chunkClose(plain.gatheredSum, indices.reduce(0) { $0 + values[$1] })
        #expect(plain == f.outputs && plain == control.outputs)
        #expect(try swiftChunkPrimal(x, p: p, routing: routing) == plain)
        for (a, b) in [(1.3, -0.4), (-0.7, 2.1), (0.0, 0.0), (0, 1), (1, 0)] {
            let seeds = OutputCotangents(sumSquares: a, gatheredSum: b)
            let reverseResult = chunkReverse(f.residuals, seeds: seeds)
            let loopReverse = swiftChunkReverse(control.residuals, seeds: seeds)
            #expect(reverseResult == loopReverse)
            let combined = try chunkValueAndGradient(x, p: p, routing: routing, seeds: seeds)
            let loopCombined = try swiftChunkValueAndGradient(x, p: p, routing: routing, seeds: seeds)
            #expect(combined.outputs == plain && combined.gradients == reverseResult)
            #expect(loopCombined.outputs == combined.outputs && loopCombined.gradients == combined.gradients)
            var multiplicities = [Int](repeating: 0, count: x.count)
            for i in indices {
                multiplicities[i] += 1
            }
            let dh = x.indices.map { 2 * a * values[$0] + b * Double(multiplicities[$0]) }
            let dx = x.indices.map { dh[$0] * p * cos(p * x[$0]) }
            let dp = x.indices.reduce(0.0) { $0 + dh[$1] * x[$1] * cos(p * x[$1]) }
            for i in x.indices {
                chunkClose(reverseResult.x[i], dx[i])
            }
            chunkClose(reverseResult.p, dp)
        }
    }
}

@Test func chunkFiniteDifferencesAndIndependentDirectionalPairing() throws {
    let x = [0.2, -0.7, 1.4], p = 0.8, indices = [2, 0, 2]
    let route = try Routing(count: x.count, indices: indices)
    let a = 1.3, b = -0.4, step = 1e-6
    let f = try chunkAugmentedForward(x, p: p, routing: route)
    let r = chunkReverse(f.residuals, seeds: OutputCotangents(sumSquares: a, gatheredSum: b))
    func loss(_ values: [Double], _ parameter: Double) -> Double {
        // A separate scalar mathematical oracle, not either program's reduction.
        let h = values.map { sin(parameter * $0) }
        return a * h.reduce(0) { $0 + $1 * $1 } + b * indices.reduce(0) { $0 + h[$1] }
    }
    for i in x.indices {
        var plus = x, minus = x
        plus[i] += step
        minus[i] -= step
        chunkClose(r.x[i], (loss(plus, p) - loss(minus, p)) / (2 * step), tolerance: 2e-8)
    }
    chunkClose(r.p, (loss(x, p + step) - loss(x, p - step)) / (2 * step), tolerance: 2e-8)
    let tx = [0.3, -0.6, 0.9], tp = -0.6
    let th = x.indices.map { cos(p * x[$0]) * (p * tx[$0] + x[$0] * tp) }
    let ty0 = x.indices.reduce(0.0) { $0 + 2 * sin(p * x[$1]) * th[$1] }
    let ty1 = indices.reduce(0.0) { $0 + th[$1] }
    chunkClose(zip(r.x, tx).reduce(r.p * tp) { $0 + $1.0 * $1.1 }, a * ty0 + b * ty1)
}
