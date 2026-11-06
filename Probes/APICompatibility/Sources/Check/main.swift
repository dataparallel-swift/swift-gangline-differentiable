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

func invoke(_ body: (UnsafeBufferPointer<Double>, UnsafeMutableBufferPointer<Double>,
                     UnsafeMutableBufferPointer<Double>, Double, [Int]) -> Void,
            input: [Double], scratch: inout [Double], output: inout [Double], scale: Double, route: [Int])
{
    input.withUnsafeBufferPointer { input in
        scratch.withUnsafeMutableBufferPointer { scratch in
            output.withUnsafeMutableBufferPointer { output in body(input, scratch, output, scale, route) }
        }
    }
}

let adjustment = CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 0
for input: [Double] in [[1, -2, 3.5, 0], [0.25, 12, -7.125, 2]] {
    for scale in [-2.5, 0, 0.25, 3.0] {
        for route in [[2, 0, 2, 1], [0, 1, 2, 3]] {
            var actualScratch = [Double](repeating: -99, count: 4), actualOutput = actualScratch
            var originalScratch = actualScratch, originalOutput = actualScratch
            for _ in 0 ..< 2 {
                invoke({ generated($0, $1, $2, scale: $3, route: $4) }, input: input,
                       scratch: &actualScratch, output: &actualOutput, scale: scale, route: route)
                invoke({ Original.kernel($0, $1, $2, scale: $3, route: $4) }, input: input,
                       scratch: &originalScratch, output: &originalOutput, scale: scale + adjustment, route: route)
                let shared = input.map { $0 * 2 * (scale + adjustment) }
                let expectedScratch = (0 ..< 4).map { shared[3 - $0] + 1 }
                let expectedOutput = route.map { Double(Int(shared[$0])) + 0.25 }
                precondition(actualScratch == expectedScratch && actualOutput == expectedOutput)
                precondition(actualScratch == originalScratch && actualOutput == originalOutput)
            }
        }
    }
}

print("PASS: generated == unchanged upstream kernel == independent control; 32 invocations")
import Original
