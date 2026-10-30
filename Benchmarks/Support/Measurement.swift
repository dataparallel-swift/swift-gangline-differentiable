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

import Dispatch
import Foundation
#if os(Linux)
    import Glibc
#else
    import Darwin
#endif

@usableFromInline
struct Audit {
    @usableFromInline let begin: (@convention(c) () -> Void)?
    @usableFromInline let end: (@convention(c) () -> UInt64)?

    @usableFromInline init() {
        if let a = dlsym(nil, "gangline_audit_begin"), let b = dlsym(nil, "gangline_audit_end") {
            self.begin = unsafeBitCast(a, to: (@convention(c) () -> Void).self)
            self.end = unsafeBitCast(b, to: (@convention(c) () -> UInt64).self)
        } else {
            self.begin = nil
            self.end = nil
        }
    }
}

@usableFromInline
struct Sample: Encodable {
    @usableFromInline let primalNanoseconds: UInt64
    @usableFromInline let augmentedForwardNanoseconds: UInt64
    @usableFromInline let reverseNanoseconds: UInt64
    @usableFromInline let valueAndGradientNanoseconds: UInt64
    @usableFromInline let primalAllocationCalls: UInt64?
    @usableFromInline let augmentedForwardAllocationCalls: UInt64?
    @usableFromInline let reverseAllocationCalls: UInt64?
    @usableFromInline let valueAndGradientAllocationCalls: UInt64?

    @usableFromInline
    init(primalNanoseconds: UInt64, augmentedForwardNanoseconds: UInt64,
         reverseNanoseconds: UInt64, valueAndGradientNanoseconds: UInt64,
         primalAllocationCalls: UInt64?, augmentedForwardAllocationCalls: UInt64?,
         reverseAllocationCalls: UInt64?, valueAndGradientAllocationCalls: UInt64?)
    {
        self.primalNanoseconds = primalNanoseconds
        self.augmentedForwardNanoseconds = augmentedForwardNanoseconds
        self.reverseNanoseconds = reverseNanoseconds
        self.valueAndGradientNanoseconds = valueAndGradientNanoseconds
        self.primalAllocationCalls = primalAllocationCalls
        self.augmentedForwardAllocationCalls = augmentedForwardAllocationCalls
        self.reverseAllocationCalls = reverseAllocationCalls
        self.valueAndGradientAllocationCalls = valueAndGradientAllocationCalls
    }
}

private struct Record: Encodable {
    let implementation: String
    let elements: Int
    let gatherCount: Int
    let round: Int
    let iterations: Int
    let warmups: Int
    let instrumented: Bool
    let samples: [Sample]
    let checksum: Double
}

/// All callbacks here are nonescaping, supplied as statically named concrete
/// functions below. This is benchmark plumbing outside the sample program.
@inlinable
@inline(__always)
public func measure<P, F, R, G>(
    name: String, count: Int, gatherCount: Int, round: Int, iterations: Int,
    primal runPrimal: () throws -> P,
    forward: () throws -> F,
    reverse runReverse: (F) -> R,
    combined: () throws -> G,
    check: (P, F, R, G) -> Double
) throws {
    for _ in 0 ..< 3 {
        let p = try runPrimal(), f = try forward(), r = runReverse(f), g = try combined()
        precondition(check(p, f, r, g).isFinite)
    }
    let audit = Audit()
    var samples: [Sample] = []
    samples.reserveCapacity(iterations)
    var checksum = 0.0
    for _ in 0 ..< iterations {
        let t0 = DispatchTime.now().uptimeNanoseconds
        audit.begin?()
        let p = try runPrimal()
        let pa = audit.end?()
        let t1 = DispatchTime.now().uptimeNanoseconds
        audit.begin?()
        let f = try forward()
        let fa = audit.end?()
        let t2 = DispatchTime.now().uptimeNanoseconds
        audit.begin?()
        let r = runReverse(f)
        let ra = audit.end?()
        let t3 = DispatchTime.now().uptimeNanoseconds
        audit.begin?()
        let g = try combined()
        let ga = audit.end?()
        let t4 = DispatchTime.now().uptimeNanoseconds
        // No printing, JSON, checksum or correctness checks inside measured phases.
        precondition(check(p, f, r, g).isFinite)
        checksum += check(p, f, r, g)
        samples.append(Sample(
            primalNanoseconds: t1 - t0, augmentedForwardNanoseconds: t2 - t1,
            reverseNanoseconds: t3 - t2, valueAndGradientNanoseconds: t4 - t3,
            primalAllocationCalls: pa, augmentedForwardAllocationCalls: fa,
            reverseAllocationCalls: ra, valueAndGradientAllocationCalls: ga
        ))
    }
    try emitRecord(name: name, count: count, gatherCount: gatherCount, round: round,
                   iterations: iterations, instrumented: audit.begin != nil,
                   samples: samples, checksum: checksum)
}

public func allocationPositiveControl() {
    let audit = Audit()
    guard let begin = audit.begin, let end = audit.end else { fatalError("Missing audit interposer") }
    begin()
    let pointers = (0 ..< 64).map { _ in malloc(32)! }
    let calls = end()
    for p in pointers {
        free(p)
    }
    precondition(calls >= 64)
    print("Allocation control passed: \(calls) intercepted calls.")
}

@usableFromInline
func emitRecord(name: String, count: Int, gatherCount: Int, round: Int, iterations: Int,
                instrumented: Bool, samples: [Sample], checksum: Double) throws
{
    let record = Record(implementation: name, elements: count, gatherCount: gatherCount,
                        round: round, iterations: iterations, warmups: 3,
                        instrumented: instrumented, samples: samples, checksum: checksum)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try print(String(decoding: encoder.encode(record), as: UTF8.self))
}
