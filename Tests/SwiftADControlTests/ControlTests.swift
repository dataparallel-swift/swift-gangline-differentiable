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
import SwiftADControls
import Testing
import UpstreamSplitReference

@Test func compilerAndLibraryControlsMatchTargetAndAnalyticVJP() throws {
    var cases = [([Double](), [Int]()), ([0.2], [0, 0, 0]), ([0.2, -0.7, 1.4], [2, 0, 2])]
    for count in [64, 256, 1024] {
        cases.append(((0 ..< count).map { Double($0 % 37) / 37 - 0.5 },
                      (0 ..< count).map { $0 % max(1, count / 2) }))
    }
    for (x, indices) in cases {
        let p = 0.8
        let route = try Routing(count: x.count, indices: indices)
        let target = try augmentedForward(x, p: p, routing: route)
        for forward in [compilerForward(x, p: p, indices: indices), libraryForward(x, p: p, indices: indices)] {
            #expect(abs(forward.outputs.sumSquares - target.outputs.sumSquares) < 1e-10)
            #expect(abs(forward.outputs.gatheredSum - target.outputs.gatheredSum) < 1e-10)
            for (a, b) in [(1.3, -0.4), (-0.7, 2.1), (0.0, 0.0)] {
                let actual = applyPullback(forward, a: a, b: b)
                let expected = reverse(target.residuals, seeds: OutputCotangents(sumSquares: a, gatheredSum: b))
                var dp = 0.0
                for i in x.indices {
                    let c = Double(indices.filter { $0 == i }.count)
                    let dh = 2 * a * sin(p * x[i]) + b * c
                    let dx = dh * p * cos(p * x[i])
                    dp += dh * x[i] * cos(p * x[i])
                    #expect(abs(actual.x[i] - dx) < 1e-10)
                    #expect(abs(actual.x[i] - expected.x[i]) < 1e-10)
                }
                #expect(abs(actual.p - dp) < 1e-10)
                #expect(abs(actual.p - expected.p) < 1e-10)
            }
        }
    }
}
