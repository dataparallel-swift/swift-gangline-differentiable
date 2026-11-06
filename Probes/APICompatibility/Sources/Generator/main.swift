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

import Declaration
import Foundation
import GanglineDifferentiation

do {
    // Empty routes and NaN scalar prove capture does not execute the closures.
    var input = [Double](repeating: .nan, count: 4)
    var scratch = input, output = input
    let network = Network()
    input.withUnsafeMutableBufferPointer { input in
        scratch.withUnsafeMutableBufferPointer { scratch in
            output.withUnsafeMutableBufferPointer { output in
                network.register(UnsafeBufferPointer(input), name: "input")
                network.register(UnsafeBufferPointer(scratch), name: "scratch")
                network.register(UnsafeBufferPointer(output), name: "output")
                network.capture {
                    #if MACRO_CAPTURE
                        capturedkernel(UnsafeBufferPointer(input), scratch, output, scale: .nan, route: [])
                    #else
                        kernel(UnsafeBufferPointer(input), scratch, output, scale: .nan, route: [])
                    #endif
                }
            }
        }
    }
    let source = try network.emit(header: emittedHeader, prefix: "import Gangline\nimport GanglineSequential\nimport ScalarSupport\n")
    try source.write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
    print("COMPATIBILITY_CAPTURED: \(instrumentedCalls) scalar/routing calls; three drains")
    #if MACRO_CAPTURE
        print("DEFAULT_MACRO_BOUNDARY: \(verifyDefaultMacroBoundary())")
    #endif
} catch {
    FileHandle.standardError.write(Data("error: compatibility generation: \(error)\n".utf8))
    exit(1)
}
