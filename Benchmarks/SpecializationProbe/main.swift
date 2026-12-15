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
import Gangline
import GanglineSequential
#if os(Linux)
    import Glibc
#else
    import Darwin
#endif

@inline(__always)
func chunks(_ source: Pull<1, Never, Double>, scratch: inout [Double], chunkCount: Int) -> Double {
    var result = 0.0
    scratch.withUnsafeMutableBufferPointer { buffer in
        let storage = MutableStorageView(source: Pull(from: UnsafeBufferPointer(buffer)), sink: Push(into: buffer))
        withUnsafeMutablePointer(to: &result) { pointer in
            source.reduceAll(0, { $0 + $1 }, into: Push(shape: Shape<0>([]), into: UnsafeMutableBufferPointer(start: pointer, count: 1)), scratch: storage, strategy: .chunked(chunkCount: chunkCount), using: .sequential())
        }
    }
    return result
}

@inline(__always)
func directChunks(_ n: Int, scratch: inout [Double], chunkCount: Int, source: (Int) -> Double) -> Double {
    if n == 0 {
        return 0
    }
    if n == 1 {
        return 0 + source(0)
    }
    let count = min(n, chunkCount)
    let size = n / count, remainder = n % count
    for chunk in 0 ..< count {
        let start = chunk * size + min(chunk, remainder)
        let end = start + size + (chunk < remainder ? 1 : 0)
        var partial = source(start)
        for i in start + 1 ..< end {
            partial += source(i)
        }
        scratch[chunk] = partial
    }
    var result = 0.0
    for i in 0 ..< count {
        result += scratch[i]
    }
    return result
}

let startAudit = dlsym(nil, "gangline_audit_begin").map { unsafeBitCast($0, to: (@convention(c) () -> Void).self) }
let endAudit = dlsym(nil, "gangline_audit_end").map { unsafeBitCast($0, to: (@convention(c) () -> UInt64).self) }

@inline(__always)
func measure<T>(_ name: String, n: Int, round: Int, operation: () -> T, checksum: (T) -> Double) {
    for _ in 0 ..< 10 {
        precondition(checksum(operation()).isFinite)
    }
    var samples: [UInt64] = [], calls: [UInt64] = []
    var sum = 0.0
    for _ in 0 ..< 51 {
        let begin = DispatchTime.now().uptimeNanoseconds
        startAudit?()
        let result = operation()
        let allocations = endAudit?()
        let end = DispatchTime.now().uptimeNanoseconds
        samples.append(end - begin)
        if let allocations {
            calls.append(allocations)
        }
        sum += checksum(result)
    }
    precondition(sum.isFinite)
    let record: [String: Any] = ["stage": name, "elements": n, "round": round, "nanoseconds": samples, "allocationCalls": calls, "checksum": sum]
    let data = try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

/// Do not inline these entry points: each is an inspectable concrete pipeline.
/// Only opaqueChunks deliberately hides the source from the reduction body.
@inline(never)
func opaqueChunks(_ source: Pull<1, Never, Double>, scratch: inout [Double]) -> Double {
    chunks(source, scratch: &scratch, chunkCount: 16)
}

@inline(never)
func array_identity_visible(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    let input = Pull(from: h)
    return chunks(input, scratch: &scratch, chunkCount: 16)
}

@inline(never)
func array_identity_opaque(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    let input = Pull(from: h)
    return opaqueChunks(input, scratch: &scratch)
}

@inline(never)
func buffer_identity_visible(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    h.withUnsafeBufferPointer { buffer in
        let input = Pull(from: buffer)
        return chunks(input, scratch: &scratch, chunkCount: 16)
    }
}

@inline(never)
func buffer_identity_opaque(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    h.withUnsafeBufferPointer { buffer in
        let input = Pull(from: buffer)
        return opaqueChunks(input, scratch: &scratch)
    }
}

@inline(never)
func array_square_visible(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    let input = Pull(from: h)
    return chunks(input.map { $0 * $0 }, scratch: &scratch, chunkCount: 16)
}

@inline(never)
func array_square_opaque(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    let input = Pull(from: h)
    return opaqueChunks(input.map { $0 * $0 }, scratch: &scratch)
}

@inline(never)
func buffer_square_visible(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    h.withUnsafeBufferPointer { buffer in
        let input = Pull(from: buffer)
        return chunks(input.map { $0 * $0 }, scratch: &scratch, chunkCount: 16)
    }
}

@inline(never)
func buffer_square_opaque(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    h.withUnsafeBufferPointer { buffer in
        let input = Pull(from: buffer)
        return opaqueChunks(input.map { $0 * $0 }, scratch: &scratch)
    }
}

@inline(never)
func array_gather_visible(_ h: [Double], _ indices: [Int], scratch: inout [Double]) -> Double {
    let input = Pull(from: h)
    return chunks(gather(input, shape: Shape<1>([indices.count])) { Index([indices[$0[0]]]) }, scratch: &scratch, chunkCount: 16)
}

@inline(never)
func array_gather_opaque(_ h: [Double], _ indices: [Int], scratch: inout [Double]) -> Double {
    let input = Pull(from: h)
    return opaqueChunks(gather(input, shape: Shape<1>([indices.count])) { Index([indices[$0[0]]]) }, scratch: &scratch)
}

@inline(never)
func buffer_gather_visible(_ h: [Double], _ indices: [Int], scratch: inout [Double]) -> Double {
    h.withUnsafeBufferPointer { buffer in
        let input = Pull(from: buffer)
        return chunks(gather(input, shape: Shape<1>([indices.count])) { Index([indices[$0[0]]]) }, scratch: &scratch, chunkCount: 16)
    }
}

@inline(never)
func buffer_gather_opaque(_ h: [Double], _ indices: [Int], scratch: inout [Double]) -> Double {
    h.withUnsafeBufferPointer { buffer in
        let input = Pull(from: buffer)
        return opaqueChunks(gather(input, shape: Shape<1>([indices.count])) { Index([indices[$0[0]]]) }, scratch: &scratch)
    }
}

@inline(never)
func loops_identity(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    directChunks(h.count, scratch: &scratch, chunkCount: 16) { h[$0] }
}

@inline(never)
func loops_square(_ h: [Double], _: [Int], scratch: inout [Double]) -> Double {
    directChunks(h.count, scratch: &scratch, chunkCount: 16) { h[$0] * h[$0] }
}

@inline(never)
func loops_gather(_ h: [Double], _ indices: [Int], scratch: inout [Double]) -> Double {
    directChunks(h.count, scratch: &scratch, chunkCount: 16) { h[indices[$0]] }
}

for n in [1024, 65536] {
    let h = (0 ..< n).map { sin(0.8 * (Double($0 % 37) / 37 - 0.5)) }
    let indices = (0 ..< n).map { $0 % (n / 2) }
    var scratch = [Double](repeating: 0, count: 16)
    do {
        let expected = directChunks(n, scratch: &scratch, chunkCount: 16) { h[$0] }
        for round in 0 ..< 3 {
            for variant in round % 2 == 0 ? ["array_identity_opaque", "array_identity_visible", "buffer_identity_opaque", "buffer_identity_visible", "loops_identity"] : ["loops_identity", "buffer_identity_visible", "buffer_identity_opaque", "array_identity_visible", "array_identity_opaque"] {
                measure(variant, n: n, round: round, operation: {
                    switch variant {
                    case "array_identity_opaque": array_identity_opaque(h, indices, scratch: &scratch)
                    case "array_identity_visible": array_identity_visible(h, indices, scratch: &scratch)
                    case "buffer_identity_opaque": buffer_identity_opaque(h, indices, scratch: &scratch)
                    case "buffer_identity_visible": buffer_identity_visible(h, indices, scratch: &scratch)
                    default: loops_identity(h, indices, scratch: &scratch)
                    }
                }, checksum: { precondition($0 == expected); return $0 })
            }
        }
    }
    do {
        let expected = directChunks(n, scratch: &scratch, chunkCount: 16) { h[$0] * h[$0] }
        for round in 0 ..< 3 {
            for variant in round % 2 == 0 ? ["array_square_opaque", "array_square_visible", "buffer_square_opaque", "buffer_square_visible", "loops_square"] : ["loops_square", "buffer_square_visible", "buffer_square_opaque", "array_square_visible", "array_square_opaque"] {
                measure(variant, n: n, round: round, operation: {
                    switch variant {
                    case "array_square_opaque": array_square_opaque(h, indices, scratch: &scratch)
                    case "array_square_visible": array_square_visible(h, indices, scratch: &scratch)
                    case "buffer_square_opaque": buffer_square_opaque(h, indices, scratch: &scratch)
                    case "buffer_square_visible": buffer_square_visible(h, indices, scratch: &scratch)
                    default: loops_square(h, indices, scratch: &scratch)
                    }
                }, checksum: { precondition($0 == expected); return $0 })
            }
        }
    }
    do {
        let expected = directChunks(n, scratch: &scratch, chunkCount: 16) { h[indices[$0]] }
        for round in 0 ..< 3 {
            for variant in round % 2 == 0 ? ["array_gather_opaque", "array_gather_visible", "buffer_gather_opaque", "buffer_gather_visible", "loops_gather"] : ["loops_gather", "buffer_gather_visible", "buffer_gather_opaque", "array_gather_visible", "array_gather_opaque"] {
                measure(variant, n: n, round: round, operation: {
                    switch variant {
                    case "array_gather_opaque": array_gather_opaque(h, indices, scratch: &scratch)
                    case "array_gather_visible": array_gather_visible(h, indices, scratch: &scratch)
                    case "buffer_gather_opaque": buffer_gather_opaque(h, indices, scratch: &scratch)
                    case "buffer_gather_visible": buffer_gather_visible(h, indices, scratch: &scratch)
                    default: loops_gather(h, indices, scratch: &scratch)
                    }
                }, checksum: { precondition($0 == expected); return $0 })
            }
        }
    }
}
