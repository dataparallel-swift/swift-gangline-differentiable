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
import SwiftADControls

if CommandLine.arguments.contains("--audit-control") {
    allocationPositiveControl()
} else {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count == 3, let count = Int(arguments[0]), count >= 0, count <= 1024,
          let iterations = Int(arguments[1]), iterations > 0,
          let round = Int(arguments[2]), round >= 0
    else { fatalError("Usage: SwiftADControlBenchmark ELEMENTS(0...1024) ITERATIONS ROUND") }
    let x = (0 ..< count).map { Double($0 % 37) / 37 - 0.5 }
    let indices = (0 ..< count).map { $0 % max(1, count / 2) }
    let p = 0.8, a = 1.3, b = -0.4
    let order = round % 2 == 0 ? ["compiler-loops", "library-arrays"] : ["library-arrays", "compiler-loops"]
    for implementation in order {
        if implementation == "compiler-loops" {
            try measure(name: implementation, count: count, gatherCount: indices.count,
                        round: round, iterations: iterations,
                        primal: { compilerLoops(x, p: p, indices: indices) },
                        forward: { compilerForward(x, p: p, indices: indices) },
                        reverse: { applyPullback($0, a: a, b: b) },
                        combined: { compilerValueAndGradient(x, p: p, indices: indices, a: a, b: b) },
                        check: { p, f, r, g in
                            precondition(p == f.outputs && p == g.outputs && r == g.gradients)
                            return p.sumSquares + p.gatheredSum + r.x.reduce(0, +) + r.p
                        })
        } else {
            try measure(name: implementation, count: count, gatherCount: indices.count,
                        round: round, iterations: iterations,
                        primal: { libraryArrays(x, p: p, indices: indices) },
                        forward: { libraryForward(x, p: p, indices: indices) },
                        reverse: { applyPullback($0, a: a, b: b) },
                        combined: { libraryValueAndGradient(x, p: p, indices: indices, a: a, b: b) },
                        check: { p, f, r, g in
                            precondition(p == f.outputs && p == g.outputs && r == g.gradients)
                            return p.sumSquares + p.gatheredSum + r.x.reduce(0, +) + r.p
                        })
        }
    }
}
