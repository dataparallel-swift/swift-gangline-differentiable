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
import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
import SyntaxSupport

do {
    let source = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    let tree = Parser.parse(source: source)
    guard !tree.hasError else { throw Rejected(description: "fixture has parse errors") }
    guard let kernel = tree.statements.compactMap({ $0.item.as(FunctionDeclSyntax.self) }).first(where: { $0.name.text == "kernel" }),
          kernel.body != nil else { throw Rejected(description: "expected kernel function") }
    var prefix = tree.statements.filter { $0.item.as(FunctionDeclSyntax.self)?.name.text != "kernel" }
        .map(\.description).joined()
    var signature = kernel
    signature.body = nil
    let header = signature.trimmedDescription
    let mode = CommandLine.arguments[3]
    let result: String
    if mode == "Declaration" {
        let rewriter = try prepare(kernel)
        let rewritten = rewriter.rewrite(Syntax(kernel)).description
        guard rewriter.errors.isEmpty else { throw Rejected(description: rewriter.errors.joined(separator: "; ")) }
        prefix = prefix.replacingOccurrences(of: "import Gangline\n", with: "import GanglineDifferentiation\n")
        result = prefix + "\n" + rewritten + "\npublic let emittedHeader = \(String(reflecting: header))\n"
            + "public let instrumentedCalls = \(rewriter.count)\n"
    } else {
        result = source
    }
    try result.write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8)
    print("SOURCE_INSTRUMENTED: \(mode)")
} catch {
    FileHandle.standardError.write(Data("error: source compatibility: \(error)\n".utf8))
    exit(1)
}
