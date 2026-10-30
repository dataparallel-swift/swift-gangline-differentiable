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

// A raw Swift control with the same materialization, adjacent-pair grouping and
// reverse accumulation order as GanglineProgram.swift. It is not the AD target.

public func swiftTreePrimal(_ x: [Double], p: Double, routing: Routing) throws -> Outputs {
    try routing.validate(x)
    let h = x.map { sin(p * $0) }
    var scratch = [Double](repeating: 0, count: routing.forwardScratchCount)
    let y0 = swiftTreeSum(count: h.count, scratch: &scratch) { h[$0] * h[$0] }
    let y1 = swiftTreeSum(count: routing.indices.count, scratch: &scratch) { h[routing.indices[$0]] }
    return Outputs(sumSquares: y0, gatheredSum: y1)
}

public func swiftTreeAugmentedForward(_ x: [Double], p: Double, routing: Routing) throws -> ForwardResult {
    try routing.validate(x)
    let h = x.map { sin(p * $0) }
    var scratch = [Double](repeating: 0, count: routing.forwardScratchCount)
    let y0 = swiftTreeSum(count: h.count, scratch: &scratch) { h[$0] * h[$0] }
    let y1 = swiftTreeSum(count: routing.indices.count, scratch: &scratch) { h[routing.indices[$0]] }
    return ForwardResult(outputs: Outputs(sumSquares: y0, gatheredSum: y1),
                         residuals: Residuals(x: x, p: p, h: h, routing: routing))
}

public func swiftTreeReverse(_ saved: Residuals, seeds: OutputCotangents) -> InputCotangents {
    var dh = [Double](repeating: 0, count: saved.x.count)
    var dx = [Double](repeating: 0, count: saved.x.count)
    var dpTerms = [Double](repeating: 0, count: saved.x.count)
    var scratch = [Double](repeating: 0, count: reductionScratchCount(saved.x.count))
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
    let dp = swiftTreeSum(count: dpTerms.count, scratch: &scratch) { dpTerms[$0] }
    return InputCotangents(x: dx, p: dp)
}

public func swiftTreeValueAndGradient(_ x: [Double], p: Double, routing: Routing,
                                      seeds: OutputCotangents) throws -> (outputs: Outputs, gradients: InputCotangents)
{
    let f = try swiftTreeAugmentedForward(x, p: p, routing: routing)
    return (f.outputs, swiftTreeReverse(f.residuals, seeds: seeds))
}

/// Match upstream's separate initialized region for every reduction level,
/// including odd carry-forward. Initial zero is combined once on the left.
func swiftTreeSum(count: Int, scratch: inout [Double], value: (Int) -> Double) -> Double {
    guard count > 0 else { return 0 }
    guard count > 1 else { return 0 + value(0) }
    var currentCount = count / 2 + count % 2
    for i in 0 ..< currentCount {
        let left = value(2 * i)
        scratch[i] = 2 * i + 1 < count ? left + value(2 * i + 1) : left
    }
    var previousOffset = 0
    var nextOffset = currentCount
    while currentCount > 1 {
        let nextCount = currentCount / 2 + currentCount % 2
        for i in 0 ..< nextCount {
            let left = scratch[previousOffset + 2 * i]
            scratch[nextOffset + i] = 2 * i + 1 < currentCount ? left + scratch[previousOffset + 2 * i + 1] : left
        }
        previousOffset = nextOffset
        nextOffset += nextCount
        currentCount = nextCount
    }
    return 0 + scratch[previousOffset]
}

func reductionScratchCount(_ count: Int) -> Int {
    var count = count, total = 0
    while count > 1 {
        count = count / 2 + count % 2
        total += count
    }
    return total
}
