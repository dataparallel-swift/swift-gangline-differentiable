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
import SplitBenchmarkSupport
import UpstreamSplitReference

if CommandLine.arguments.contains("--audit-control") {
    allocationPositiveControl()
} else {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count == 3, let count = Int(arguments[0]), count >= 0,
          let iterations = Int(arguments[1]), iterations > 0,
          let round = Int(arguments[2]), round >= 0
    else { fatalError("Usage: UpstreamSplitBenchmark ELEMENTS ITERATIONS ROUND") }
    let x = (0 ..< count).map { Double($0 % 37) / 37 - 0.5 }
    let route = try Routing(count: count, indices: (0 ..< count).map { $0 % max(1, count / 2) })
    let p = 0.8
    let seeds = OutputCotangents(sumSquares: 1.3, gatheredSum: -0.4)
    // Check the matched tree control outside the timings, including both gradients.
    let f = try augmentedForward(x, p: p, routing: route)
    let c = try swiftTreeAugmentedForward(x, p: p, routing: route)
    precondition(f.outputs == c.outputs && reverse(f.residuals, seeds: seeds) == swiftTreeReverse(c.residuals, seeds: seeds))
    let chunkF = try chunkAugmentedForward(x, p: p, routing: route)
    let chunkC = try swiftChunkAugmentedForward(x, p: p, routing: route)
    precondition(chunkF.outputs == chunkC.outputs && chunkReverse(chunkF.residuals, seeds: seeds) == swiftChunkReverse(chunkC.residuals, seeds: seeds))
    let order = round % 2 == 0 ? ["gangline", "swift-tree", "gangline-chunks16", "swift-chunks16"] : ["swift-chunks16", "gangline-chunks16", "swift-tree", "gangline"]
    for implementation in order {
        if implementation == "gangline" {
            try measure(name: implementation, count: count, gatherCount: route.indices.count,
                        round: round, iterations: iterations,
                        primal: { try primal(x, p: p, routing: route) },
                        forward: { try augmentedForward(x, p: p, routing: route) },
                        reverse: { reverse($0.residuals, seeds: seeds) },
                        combined: { try valueAndGradient(x, p: p, routing: route, seeds: seeds) },
                        check: { p, f, r, g in
                            precondition(p == f.outputs && p == g.outputs && r == g.gradients)
                            return p.sumSquares + p.gatheredSum + r.x.reduce(0, +) + r.p
                        })
        } else if implementation == "swift-tree" {
            try measure(name: implementation, count: count, gatherCount: route.indices.count,
                        round: round, iterations: iterations,
                        primal: { try swiftTreePrimal(x, p: p, routing: route) },
                        forward: { try swiftTreeAugmentedForward(x, p: p, routing: route) },
                        reverse: { swiftTreeReverse($0.residuals, seeds: seeds) },
                        combined: { try swiftTreeValueAndGradient(x, p: p, routing: route, seeds: seeds) },
                        check: { p, f, r, g in
                            precondition(p == f.outputs && p == g.outputs && r == g.gradients)
                            return p.sumSquares + p.gatheredSum + r.x.reduce(0, +) + r.p
                        })
        } else if implementation == "gangline-chunks16" {
            try measure(name: implementation, count: count, gatherCount: route.indices.count,
                        round: round, iterations: iterations,
                        primal: { try chunkPrimal(x, p: p, routing: route) },
                        forward: { try chunkAugmentedForward(x, p: p, routing: route) },
                        reverse: { chunkReverse($0.residuals, seeds: seeds) },
                        combined: { try chunkValueAndGradient(x, p: p, routing: route, seeds: seeds) },
                        check: { p, f, r, g in
                            precondition(p == f.outputs && p == g.outputs && r == g.gradients)
                            return p.sumSquares + p.gatheredSum + r.x.reduce(0, +) + r.p
                        })
        } else {
            try measure(name: implementation, count: count, gatherCount: route.indices.count,
                        round: round, iterations: iterations,
                        primal: { try swiftChunkPrimal(x, p: p, routing: route) },
                        forward: { try swiftChunkAugmentedForward(x, p: p, routing: route) },
                        reverse: { swiftChunkReverse($0.residuals, seeds: seeds) },
                        combined: { try swiftChunkValueAndGradient(x, p: p, routing: route, seeds: seeds) },
                        check: { p, f, r, g in
                            precondition(p == f.outputs && p == g.outputs && r == g.gradients)
                            return p.sumSquares + p.gatheredSum + r.x.reduce(0, +) + r.p
                        })
        }
    }
}
