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

@_spi(PluginMessage) import SwiftCompilerPluginMessageHandling
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SyntaxSupport

public struct ReifyMacro: PeerMacro {
    public static func expansion(of _: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in _: some MacroExpansionContext) throws -> [DeclSyntax]
    {
        guard var function = declaration.as(FunctionDeclSyntax.self) else {
            throw Rejected(description: "Reify requires a function")
        }
        function.attributes = function.attributes.filter {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription != "Reify"
        }
        var signature = function
        signature.body = nil
        let header = signature.trimmedDescription
        function.name = .identifier("captured" + function.name.text)
        let instrument = try prepare(function)
        let rewritten = instrument.rewrite(Syntax(function)).cast(DeclSyntax.self)
        guard instrument.errors.isEmpty else { throw Rejected(description: instrument.errors.joined(separator: "; ")) }
        return [rewritten,
                DeclSyntax(stringLiteral: "public let emittedHeader = \(String(reflecting: header))"),
                DeclSyntax(stringLiteral: "public let instrumentedCalls = \(instrument.count)")]
    }
}

public struct SiteMacro: ExpressionMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax,
                                 in context: some MacroExpansionContext) throws -> ExprSyntax
    {
        // Report what the macro actually receives, without reading source files.
        let report = "node=\(node.trimmedDescription); lexical=\(context.lexicalContext.map(\.trimmedDescription))"
        return ExprSyntax(stringLiteral: String(reflecting: report))
    }
}

struct Provider: PluginProvider {
    func resolveMacro(moduleName _: String, typeName: String) throws -> any Macro.Type {
        switch typeName {
        case "ReifyMacro": ReifyMacro.self
        case "SiteMacro": SiteMacro.self
        default: throw Rejected(description: "unknown macro \(typeName)")
        }
    }
}

@main
struct Plugin {
    static func main() throws {
        let connection = try StandardIOMessageConnection()
        let listener = CompilerPluginMessageListener(connection: connection, provider: Provider())
        try listener.main()
    }
}
