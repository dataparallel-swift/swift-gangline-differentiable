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

import Differentiation
import Foundation

/// Two scalar results so both comparisons accept the same arbitrary output seeds.
public struct ADOutputs: Differentiable, Equatable {
    public var sumSquares: Double
    public var gatheredSum: Double

    public init(sumSquares: Double, gatheredSum: Double) {
        self.sumSquares = sumSquares
        self.gatheredSum = gatheredSum
    }
}

public struct ADGradients: Equatable {
    public let x: [Double]
    public let p: Double
}

/// This control intentionally retains Swift AD's opaque pullback, unlike our target.
public struct ADForward {
    public let outputs: ADOutputs
    let inputCount: Int
    let pullback: (ADOutputs.TangentVector) -> ([Double].TangentVector, Double)
}

/// Ordinary loops differentiated by compiler AD; indices must be valid for x.
/// Sums are left folds, not the upstream Gangline target's adjacent-pair trees.
@differentiable(reverse, wrt: (x, p))
public func compilerLoops(_ x: [Double], p: Double, indices: [Int]) -> ADOutputs {
    var h: [Double] = []
    for i in 0 ..< withoutDerivative(at: x.count) {
        h.append(sin(p * x[i]))
    }
    var y0 = 0.0
    for i in 0 ..< withoutDerivative(at: h.count) {
        y0 += h[i] * h[i]
    }
    var y1 = 0.0
    for j in 0 ..< withoutDerivative(at: indices.count) {
        y1 += h[indices[j]]
    }
    return ADOutputs(sumSquares: y0, gatheredSum: y1)
}

/// Library array primitives with an explicit repeated p, so p remains active.
/// The pinned library has no gather primitive: the final indexed sum remains a
/// compiler-differentiated loop. This is a mixed control, not an optimized gather.
@differentiable(reverse, wrt: (x, p))
public func libraryArrays(_ x: [Double], p: Double, indices: [Int]) -> ADOutputs {
    let repeated = repeatElement(p, count: withoutDerivative(at: x.count))
    let h = differentiableZipWith(repeated, x) { p, x in sin(p * x) }
    let y0 = h.differentiableReduce(0) { $0 + $1 * $1 }
    var y1 = 0.0
    for j in 0 ..< withoutDerivative(at: indices.count) {
        y1 += h[indices[j]]
    }
    return ADOutputs(sumSquares: y0, gatheredSum: y1)
}

public func compilerForward(_ x: [Double], p: Double, indices: [Int]) -> ADForward {
    let f = valueWithPullback(at: x, p) { x, p in compilerLoops(x, p: p, indices: indices) }
    return ADForward(outputs: f.value, inputCount: x.count, pullback: f.pullback)
}

public func libraryForward(_ x: [Double], p: Double, indices: [Int]) -> ADForward {
    let f = valueWithPullback(at: x, p) { x, p in libraryArrays(x, p: p, indices: indices) }
    return ADForward(outputs: f.value, inputCount: x.count, pullback: f.pullback)
}

public func applyPullback(_ f: ADForward, a: Double, b: Double) -> ADGradients {
    let gradient = f.pullback(.init(sumSquares: a, gatheredSum: b))
    // Array's empty differentiable view can represent a structurally zero tangent.
    let dx = gradient.0.base.isEmpty ? [Double](repeating: 0, count: f.inputCount) : gradient.0.base
    return ADGradients(x: dx, p: gradient.1)
}

public func compilerValueAndGradient(_ x: [Double], p: Double, indices: [Int],
                                     a: Double, b: Double) -> (outputs: ADOutputs, gradients: ADGradients)
{
    let f = compilerForward(x, p: p, indices: indices)
    return (f.outputs, applyPullback(f, a: a, b: b))
}

public func libraryValueAndGradient(_ x: [Double], p: Double, indices: [Int],
                                    a: Double, b: Double) -> (outputs: ADOutputs, gradients: ADGradients)
{
    let f = libraryForward(x, p: p, indices: indices)
    return (f.outputs, applyPullback(f, a: a, b: b))
}
