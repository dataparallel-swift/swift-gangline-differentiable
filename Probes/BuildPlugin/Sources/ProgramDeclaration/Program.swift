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

import GanglineDifferentiation
import KernelSupport

/// Host and generated numerical target both depend on KernelSupport. Neither the
/// declaration nor generator depends on the target that consumes generated code.
public func makeKernel() -> Network {
    let p = Network()
    let a = p.external("a", count: 4)
    let b = p.external("b", count: 4)
    let out = p.external("out", count: 3)
    let twice = UnaryFunction("ScalarFunctions.twice", reference: ScalarFunctions.twice)
    let triple = UnaryFunction("ScalarFunctions.triple", reference: ScalarFunctions.triple)
    let plusOne = UnaryFunction("ScalarFunctions.plusOne", reference: ScalarFunctions.plusOne)
    let iota = IndexFunction("ScalarFunctions.iota", reference: ScalarFunctions.iota)
    let zero = IndexFunction("ScalarFunctions.zero", reference: ScalarFunctions.zero)
    _ = triple // Used by the declaration-change integration check.
    let early = p.pull(a)
    let shared = early.map(twice)
    p.push(into: a).drain(from: p.generate(count: 4, iota))
    p.push(into: b).drain(from: shared)
    scatter(into: p.accumulate(into: out), indices: [0, 1, 0, nil])
        .drain(from: shared.gather([2, 0, 2, 1]))
    p.push(into: a).drain(from: p.pull(b).map(plusOne))
    p.push(into: b).drain(from: p.generate(count: 4, zero))
    p.discard(intoDomain: a).drain(from: shared)
    return p
}

/// The generator can expose generation without exporting its implementation module.
public func generateKernel() throws -> String {
    try makeKernel().emitSwift()
}
