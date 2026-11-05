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

import KernelSupport

/// No import of GanglineDifferentiation or ProgramDeclaration. The generated
/// function is compiled into this target by SwiftPM's ordinary build graph.
func control(_ a: UnsafeMutableBufferPointer<Real>,
             _ b: UnsafeMutableBufferPointer<Real>,
             _ out: UnsafeMutableBufferPointer<Real>, scale: Real)
{
    for i in 0 ..< 4 {
        a[i] = Real(i + 1)
    }
    for i in 0 ..< 4 {
        b[i] = a[i] * scale
    }
    out[0] += a[2] * scale
    out[1] += a[0] * scale
    out[0] += a[2] * scale
    for i in 0 ..< 4 {
        a[i] = b[i] + 1
    }
    for i in 0 ..< 4 {
        b[i] = 0
    }
}

func invoke(_ body: (UnsafeMutableBufferPointer<Real>, UnsafeMutableBufferPointer<Real>,
                     UnsafeMutableBufferPointer<Real>) -> Void,
            _ a: inout [Real], _ b: inout [Real], _ out: inout [Real])
{
    a.withUnsafeMutableBufferPointer { av in
        b.withUnsafeMutableBufferPointer { bv in
            out.withUnsafeMutableBufferPointer { ov in body(av, bv, ov) }
        }
    }
}

let scale = Real(CommandLine.arguments[1])!
var a = [Real](repeating: -99, count: 4)
var b = [Real](repeating: -99, count: 4)
var out: [Real] = [100, 200, 300]
var expectedA = a, expectedB = b, expectedOut = out
for _ in 0 ..< 2 {
    invoke(generated, &a, &b, &out)
    invoke({ control($0, $1, $2, scale: scale) }, &expectedA, &expectedB, &expectedOut)
    precondition(a == expectedA && b == expectedB && out == expectedOut)
}

precondition(out == [100 + 12 * scale, 200 + 2 * scale, 300])
print("plugin-generated program == independent loops; scale=\(scale), out=\(out)")
