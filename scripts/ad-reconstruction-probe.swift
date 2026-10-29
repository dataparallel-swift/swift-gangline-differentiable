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

// Standalone research reconstruction, independent of the excluded packages.
// Run: scripts/run-linux.sh swift scripts/ad-reconstruction-probe.swift
import Foundation

protocol BinaryElement {
    func value(_ a: Double, _ b: Double) -> Double
    func pullback(_ a: Double, _ b: Double, _ seed: Double) -> (Double, Double)
}

struct Blend: BinaryElement {
    func value(_ a: Double, _ b: Double) -> Double {
        a * exp(-b) + sin(a * b)
    }

    /// Analytic oracle; restarting compiler AD should derive this independently.
    func pullback(_ a: Double, _ b: Double, _ seed: Double) -> (Double, Double) {
        (seed * (exp(-b) + b * cos(a * b)),
         seed * (-a * exp(-b) + a * cos(a * b)))
    }
}

typealias ArrayPullback = ([Double]) -> ([Double], [Double])

/// One whole-array closure; no stored per-element closures. Captured Arrays
/// preserve input values under ordinary Swift value semantics.
func zipVJP(
    _ a: [Double], _ b: [Double], _ element: some BinaryElement, coefficients: Bool
) -> (value: [Double], pullback: ArrayPullback) {
    precondition(a.count == b.count)
    let value = a.indices.map { element.value(a[$0], b[$0]) }
    if coefficients {
        let partials = a.indices.map { element.pullback(a[$0], b[$0], 1) }
        return (value, { seed in
            precondition(seed.count == partials.count)
            var da = [Double](repeating: 0, count: seed.count)
            var db = da
            for i in seed.indices {
                da[i] = seed[i] * partials[i].0
                db[i] = seed[i] * partials[i].1
            }
            return (da, db)
        })
    }
    return (value, { seed in
        precondition(seed.count == a.count)
        var da = [Double](repeating: 0, count: a.count)
        var db = da
        for i in a.indices {
            (da[i], db[i]) = element.pullback(a[i], b[i], seed[i])
        }
        return (da, db)
    })
}

/// IDs are local to this tape. This demonstration exposes no Reverse wrappers
/// or cross-tape value operations and makes no production lifetime claims.
final class ScalarTape {
    struct Node {
        let value: Double
        let parents: [(Int, Double)]
    }

    private var nodes: [Node] = []

    func value(_ id: Int) -> Double {
        precondition(nodes.indices.contains(id))
        return nodes[id].value
    }

    private func append(_ value: Double, parents: [(Int, Double)]) -> Int {
        precondition(nodes.count < Int.max)
        precondition(parents.allSatisfy { nodes.indices.contains($0.0) })
        let id = nodes.count
        nodes.append(Node(value: value, parents: parents))
        return id
    }

    func input(_ value: Double) -> Int {
        append(value, parents: [])
    }

    func add(_ a: Int, _ b: Int) -> Int {
        append(value(a) + value(b), parents: [(a, 1), (b, 1)])
    }

    func multiply(_ a: Int, _ b: Int) -> Int {
        append(value(a) * value(b), parents: [(a, value(b)), (b, value(a))])
    }

    func reverse(_ output: Int, seed: Double) -> [Double] {
        precondition(nodes.indices.contains(output))
        var adjoints = [Double](repeating: 0, count: nodes.count)
        adjoints[output] = seed
        for i in stride(from: output, through: 0, by: -1) {
            for (parent, partial) in nodes[i].parents {
                adjoints[parent] += adjoints[i] * partial
            }
        }
        return adjoints
    }
}

func checkClose(_ actual: Double, _ expected: Double) {
    precondition(actual.isFinite && expected.isFinite)
    precondition(abs(actual - expected) <= 2e-7 * max(1, abs(expected)),
                 "actual \(actual), expected \(expected)")
}

func difference(_ x: Double, _ body: (Double) -> Double) -> Double {
    let epsilon = 1e-6
    return (body(x + epsilon) - body(x - epsilon)) / (2 * epsilon)
}

func checkConcrete() {
    let element = Blend()
    let cases: [([Double], [Double], [Double])] = [
        ([], [], []),
        ([0.2], [-0.4], [-1.7]),
        ([0.2, -0.7, 1.4], [-0.4, 0.8, 0.1], [1.3, 0, -2.1]),
    ]
    for (a, b, seed) in cases {
        let inputs = zipVJP(a, b, element, coefficients: false)
        let coefficients = zipVJP(a, b, element, coefficients: true)
        precondition(inputs.value == coefficients.value)
        for seeds in [seed, seed.map { -0.3 * $0 }] {
            let reference = inputs.pullback(seeds)
            let saved = coefficients.pullback(seeds)
            for i in a.indices {
                let da = difference(a[i]) { seeds[i] * element.value($0, b[i]) }
                let db = difference(b[i]) { seeds[i] * element.value(a[i], $0) }
                checkClose(reference.0[i], da)
                checkClose(reference.1[i], db)
                checkClose(saved.0[i], da)
                checkClose(saved.1[i], db)
            }
        }
    }
}

func checkTape() {
    for (x, y, seed) in [(0.7, -1.2, 1.3), (-0.4, 0.8, -2.1), (0.0, 1.0, 0.0)] {
        let tape = ScalarTape()
        let xi = tape.input(x), yi = tape.input(y)
        let h = tape.multiply(xi, yi)
        let q = tape.multiply(h, h)
        let z = tape.add(q, h)
        func objective(_ a: Double, _ b: Double) -> Double {
            let shared = a * b
            return shared * shared + shared
        }
        checkClose(tape.value(z), objective(x, y))
        for s in [seed, -0.3 * seed] {
            let gradient = tape.reverse(z, seed: s)
            checkClose(gradient[xi], s * (2 * x * y + 1) * y)
            checkClose(gradient[yi], s * (2 * x * y + 1) * x)
            checkClose(gradient[xi], difference(x) { s * objective($0, y) })
            checkClose(gradient[yi], difference(y) { s * objective(x, $0) })
        }
    }
}

checkConcrete()
checkTape()
print("Reconstruction checks passed: concrete inputs/coefficients and shared scalar tape.")
