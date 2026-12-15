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

/// Diagnostic only: compare identical trees with reusable initialized scratch.
/// The first level reads a lazy producer; later levels use direct scratch access.
@inline(__always)
func directTree(_ n: Int, scratch: inout [Double], source: (Int) -> Double) -> Double {
    if n == 0 {
        return 0
    }
    if n == 1 {
        return 0 + source(0)
    }
    var count = n / 2 + n % 2
    for j in 0 ..< count {
        let i = 2 * j
        scratch[j] = i + 1 < n ? source(i) + source(i + 1) : source(i)
    }
    var offset = 0
    var destination = count
    while count > 1 {
        let nextCount = count / 2 + count % 2
        for j in 0 ..< nextCount {
            let i = 2 * j
            scratch[destination + j] = i + 1 < count ? scratch[offset + i] + scratch[offset + i + 1] : scratch[offset + i]
        }
        offset = destination
        destination += nextCount
        count = nextCount
    }
    return 0 + scratch[offset]
}

func upstream(_ source: Pull<1, Never, Double>, scratch: inout [Double]) -> Double {
    var result = 0.0
    scratch.withUnsafeMutableBufferPointer { buffer in
        let storage = MutableStorageView(source: Pull(from: UnsafeBufferPointer(buffer)), sink: Push(into: buffer))
        withUnsafeMutablePointer(to: &result) { pointer in
            source.reduceAll(0, { $0 + $1 }, into: Push(shape: Shape<0>([]), into: UnsafeMutableBufferPointer(start: pointer, count: 1)), scratch: storage, strategy: .tree, using: .sequential())
        }
    }
    return result
}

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

for n in [1024, 65536] {
    let x = (0 ..< n).map { Double($0 % 37) / 37 - 0.5 }
    let p = 0.8
    let h = x.map { sin(p * $0) }
    let indices = (0 ..< n).map { $0 % (n / 2) }
    var scratch = [Double](repeating: 0, count: ReduceAllStrategy.tree.scratchCount(for: n))
    // Include a hybrid: ordinary Gangline first-level producers, direct later
    // levels. This separates lazy source access from repeated tree reconstruction.
    for kind in ["identity", "square", "gather"] {
        let source: Pull<1, Never, Double> = switch kind {
        case "square": Pull(from: h).map { $0 * $0 }
        case "gather": gather(Pull(from: h), shape: Shape<1>([n])) { Index([indices[$0[0]]]) }
        default: Pull(from: h)
        }
        @inline(__always)
        func loops(_ scratch: inout [Double]) -> Double {
            switch kind {
            case "square": directTree(n, scratch: &scratch) { h[$0] * h[$0] }
            case "gather": directTree(n, scratch: &scratch) { h[indices[$0]] }
            default: directTree(n, scratch: &scratch) { h[$0] }
            }
        }
        let expected = loops(&scratch)
        precondition(upstream(source, scratch: &scratch) == expected)
        precondition(directTree(n, scratch: &scratch) { source.produce(at: Index([$0])) } == expected)
        for round in 0 ..< 3 {
            let order = round % 2 == 0 ? ["upstream", "hybrid", "loops"] : ["loops", "hybrid", "upstream"]
            for implementation in order {
                measure("\(kind)-\(implementation)", n: n, round: round, operation: {
                    switch implementation {
                    case "upstream": upstream(source, scratch: &scratch)
                    case "hybrid": directTree(n, scratch: &scratch) { source.produce(at: Index([$0])) }
                    default: loops(&scratch)
                    }
                }, checksum: { value in precondition(value == expected); return value })
            }
        }
    }
    for kind in ["identity", "square", "gather"] {
        let source: Pull<1, Never, Double> = switch kind {
        case "square": Pull(from: h).map { $0 * $0 }
        case "gather": gather(Pull(from: h), shape: Shape<1>([n])) { Index([indices[$0[0]]]) }
        default: Pull(from: h)
        }
        for chunkCount in [1, 16, 256] {
            var chunkScratch = [Double](repeating: 0, count: ReduceAllStrategy.chunked(chunkCount: chunkCount).scratchCount(for: n))
            @inline(__always)
            func loops(_ scratch: inout [Double]) -> Double {
                switch kind {
                case "square": directChunks(n, scratch: &scratch, chunkCount: chunkCount) { h[$0] * h[$0] }
                case "gather": directChunks(n, scratch: &scratch, chunkCount: chunkCount) { h[indices[$0]] }
                default: directChunks(n, scratch: &scratch, chunkCount: chunkCount) { h[$0] }
                }
            }
            let expected = loops(&chunkScratch)
            for round in 0 ..< 3 {
                for implementation in round % 2 == 0 ? ["chunks", "loops"] : ["loops", "chunks"] {
                    measure("\(kind)-\(implementation)-c\(chunkCount)", n: n, round: round,
                            operation: { implementation == "chunks" ? chunks(source, scratch: &chunkScratch, chunkCount: chunkCount) : loops(&chunkScratch) },
                            checksum: { precondition($0 == expected); return $0 })
                }
            }
        }
    }
    for round in 0 ..< 3 {
        measure("map-gangline", n: n, round: round,
                operation: { Array(Pull(from: x).map { sin(p * $0) }, using: .sequential()) },
                checksum: { precondition($0 == h); return $0[0] })
        measure("map-swift", n: n, round: round,
                operation: {
                    var result = [Double](repeating: 0, count: x.count)
                    for i in x.indices {
                        result[i] = sin(p * x[i])
                    }
                    return result
                },
                checksum: { precondition($0 == h); return $0[0] })
    }
}
