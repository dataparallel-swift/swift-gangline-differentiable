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

import Testing
import UpstreamSplitReference

private typealias W = WriteThriceReference

private func mutationOracle(_ x: [Double], _ w: [Double], _ u: [Double], _ route: [Int]) -> [Double] {
    var output = x
    for j in w.indices {
        output[route[j]] += w[j]
    }
    for i in u.indices {
        output[i] += u[i]
    }
    return output
}

@Test func writeThriceIntegerMatchesSequentialControl() throws {
    for count in [1, 2, 5, 10, 17] {
        var expected = Array(0 ..< count)
        for j in 0 ..< 10 {
            expected[(j * j) % count] += 1
        }
        for i in expected.indices {
            expected[i] += 1
        }
        #expect(try W.integer(count) == expected)
        #expect(try W.integer(count) == expected)
    }
    #expect(try W.integer(10) == [2, 4, 3, 4, 7, 7, 9, 8, 9, 12])
    #expect(throws: W.InvalidInput.nonpositiveCount) { try W.integer(0) }
    #expect(throws: W.InvalidInput.nonpositiveCount) { try W.integer(-1) }
}

@Test func writeThricePrimalAndSplitMatchIndependentControls() throws {
    let cases: [([Double], [Double], [Double], [Int])] = [
        ([], [], [], []),
        ([2], [], [-3], []),
        ([2], [1, -4, 0.5], [-3], [0, 0, 0]),
        ([2, -1, 4], [0.5, -2, 3, 1], [-3, 2, 0.25], [2, 0, 2, 2]),
    ]
    for (x, w, u, route) in cases {
        let routing = try Routing(count: x.count, indices: route)
        let expected = mutationOracle(x, w, u, route)
        var storage = [Double](repeating: .nan, count: x.count)
        for _ in 0 ..< 2 {
            try W.primal(x, contributions: w, increments: u, routing: routing, into: &storage)
            #expect(storage == expected)
            #expect(try W.primal(x, contributions: w, increments: u, routing: routing) == expected)
            let f = try W.forward(x, contributions: w, increments: u, routing: routing)
            #expect(f.output == expected)
            for seed in [x.map { _ in 0.0 }, x.indices.map { Double($0) - 0.75 }] {
                let r = try W.reverse(f.residuals, seed: seed)
                #expect(r.x == seed && r.increments == seed)
                // Independent transpose: one unit basis perturbation per input.
                for j in w.indices {
                    var direction = [Double](repeating: 0, count: x.count)
                    direction[route[j]] += 1
                    let expectedContribution = zip(seed, direction).reduce(0) { $0 + $1.0 * $1.1 }
                    #expect(r.contributions[j] == expectedContribution)
                }
                #expect(try W.reverse(f.residuals, seed: seed) == r)
            }
        }
    }
}

@Test func writeThriceFiniteDifferencesForEveryActiveInput() throws {
    let x = [0.2, -0.7, 1.4], w = [0.3, -0.4, 0.9], u = [-0.1, 0.6, 0.8]
    let route = [2, 0, 2], seed = [0.7, -1.2, 0.4]
    let routing = try Routing(count: x.count, indices: route)
    let f = try W.forward(x, contributions: w, increments: u, routing: routing)
    let r = try W.reverse(f.residuals, seed: seed)
    let inputs = [x, w, u], gradients = [r.x, r.contributions, r.increments]
    let step = 1e-6
    for group in inputs.indices {
        for i in inputs[group].indices {
            var plus = inputs, minus = inputs
            plus[group][i] += step
            minus[group][i] -= step
            func loss(_ values: [[Double]]) -> Double {
                zip(mutationOracle(values[0], values[1], values[2], route), seed).reduce(0) { $0 + $1.0 * $1.1 }
            }
            let difference = (loss(plus) - loss(minus)) / (2 * step)
            #expect(abs(difference - gradients[group][i]) < 1e-8)
        }
    }
}

@Test func writeThriceResidualsSurviveCallerMutationAndRepeatedReverse() throws {
    var x = [2.0, -1], w = [3.0, 4], u = [0.5, -2], route = [1, 1]
    let f = try W.forward(x, contributions: w, increments: u, routing: Routing(count: 2, indices: route))
    x[0] = 99; w[0] = 99; u[0] = 99; route[0] = 0
    var output = f.output
    output[0] = 99
    var seed = [0.2, -0.7]
    let r = try W.reverse(f.residuals, seed: seed)
    seed[1] = 99
    #expect(r.x == [0.2, -0.7] && r.contributions == [-0.7, -0.7])
    #expect(f.output == [2.5, 4])
    let other = try W.reverse(f.residuals, seed: [3, 5])
    #expect(other.contributions == [5, 5] && other.increments == [3, 5])
    #expect(try W.reverse(f.residuals, seed: [0.2, -0.7]) == r)
}

@Test func writeThriceRejectsInvalidShapesAndRoutes() throws {
    let routing = try Routing(count: 2, indices: [1])
    #expect(throws: ReferenceError.inputCount(expected: 2, actual: 1)) {
        try W.primal([1], contributions: [2], increments: [0], routing: routing)
    }
    #expect(throws: W.InvalidInput.contributionCount) {
        try W.primal([1, 2], contributions: [], increments: [0, 0], routing: routing)
    }
    #expect(throws: W.InvalidInput.incrementCount) {
        try W.primal([1, 2], contributions: [3], increments: [], routing: routing)
    }
    #expect(throws: ReferenceError.invalidIndex(position: 0, index: 2, count: 2)) {
        try Routing(count: 2, indices: [2])
    }
    #expect(throws: ReferenceError.invalidIndex(position: 0, index: -1, count: 2)) {
        try Routing(count: 2, indices: [-1])
    }
    var wrongDestination = [42.0]
    #expect(throws: W.InvalidInput.destinationCount) {
        try W.primal([1, 2], contributions: [3], increments: [0, 0], routing: routing, into: &wrongDestination)
    }
    #expect(wrongDestination == [42])
    let f = try W.forward([1, 2], contributions: [3], increments: [0, 0], routing: routing)
    #expect(throws: W.InvalidInput.seedCount) { try W.reverse(f.residuals, seed: [1]) }
}
