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

// Matched loop control for the 16-chunk benchmark variant.
import Foundation

public func swiftChunkPrimal(_ x: [Double], p: Double, routing: Routing) throws -> Outputs {
    try routing.validate(x)
    let h = x.map { sin(p * $0) }
    var scratch = [Double](repeating: 0, count: max(chunkScratchCount(x.count), chunkScratchCount(routing.indices.count)))
    let y0 = swiftChunkSum(count: h.count, scratch: &scratch) { h[$0] * h[$0] }
    let y1 = swiftChunkSum(count: routing.indices.count, scratch: &scratch) { h[routing.indices[$0]] }
    return Outputs(sumSquares: y0, gatheredSum: y1)
}

public func swiftChunkAugmentedForward(_ x: [Double], p: Double, routing: Routing) throws -> ForwardResult {
    try routing.validate(x)
    let h = x.map { sin(p * $0) }
    var scratch = [Double](repeating: 0, count: max(chunkScratchCount(x.count), chunkScratchCount(routing.indices.count)))
    let y0 = swiftChunkSum(count: h.count, scratch: &scratch) { h[$0] * h[$0] }
    let y1 = swiftChunkSum(count: routing.indices.count, scratch: &scratch) { h[routing.indices[$0]] }
    return ForwardResult(outputs: Outputs(sumSquares: y0, gatheredSum: y1),
                         residuals: Residuals(x: x, p: p, h: h, routing: routing))
}

public func swiftChunkReverse(_ saved: Residuals, seeds: OutputCotangents) -> InputCotangents {
    var dh = [Double](repeating: 0, count: saved.x.count)
    var dx = [Double](repeating: 0, count: saved.x.count)
    var dpTerms = [Double](repeating: 0, count: saved.x.count)
    var scratch = [Double](repeating: 0, count: chunkScratchCount(saved.x.count))
    for i in saved.routing.indices {
        dh[i] += seeds.gatheredSum
    }
    for i in dh.indices {
        dh[i] += seeds.sumSquares * (2 * saved.h[i])
    }
    for i in dh.indices {
        let c = cos(saved.p * saved.x[i])
        dx[i] = dh[i] * saved.p * c
        dpTerms[i] = dh[i] * saved.x[i] * c
    }
    let dp = swiftChunkSum(count: dpTerms.count, scratch: &scratch) { dpTerms[$0] }
    return InputCotangents(x: dx, p: dp)
}

public func swiftChunkValueAndGradient(_ x: [Double], p: Double, routing: Routing,
                                       seeds: OutputCotangents) throws -> (outputs: Outputs, gradients: InputCotangents)
{
    let f = try swiftChunkAugmentedForward(x, p: p, routing: routing)
    return (f.outputs, swiftChunkReverse(f.residuals, seeds: seeds))
}

func chunkScratchCount(_ n: Int) -> Int {
    n > 1 ? min(n, 16) : 0
}

func swiftChunkSum(count n: Int, scratch: inout [Double], value: (Int) -> Double) -> Double {
    if n == 0 {
        return 0
    }
    if n == 1 {
        return 0 + value(0)
    }
    let count = min(n, 16), size = n / min(n, 16), remainder = n % min(n, 16)
    for chunk in 0 ..< count {
        let start = chunk * size + min(chunk, remainder)
        let end = start + size + (chunk < remainder ? 1 : 0)
        var partial = value(start)
        for i in start + 1 ..< end {
            partial += value(i)
        }
        scratch[chunk] = partial
    }
    var result = 0.0
    for i in 0 ..< count {
        result += scratch[i]
    }
    return result
}
