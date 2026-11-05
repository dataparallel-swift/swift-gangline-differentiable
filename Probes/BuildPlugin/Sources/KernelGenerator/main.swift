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

import Foundation
import ProgramDeclaration

// The build tool performs actual Swift capture/analysis/emission. No subprocess,
// Python, source parser, or recursive package build is required.
do {
    guard CommandLine.arguments.count == 2 else {
        throw NSError(domain: "KernelGenerator", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "expected generated Swift output path"])
    }
    let source = try generateKernel()
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    try source.write(to: output, atomically: true, encoding: .utf8)
    print("GANGLINE_GENERATOR_RAN: captured and emitted six drains")
} catch {
    FileHandle.standardError.write(Data("error: Gangline generation failed: \(error)\n".utf8))
    exit(1)
}
