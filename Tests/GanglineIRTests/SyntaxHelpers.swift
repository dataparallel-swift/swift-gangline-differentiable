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

import GanglineIR
import SwiftParser
import SwiftSyntax

func code(_ source: String, captures: [String: ValueID] = [:]) -> SwiftFragment {
    let tree = Parser.parse(source: source)
    precondition(!tree.hasError)
    let expression = tree.statements.first!.item.as(ExprSyntax.self)!
    let visitor = NamedReferences(viewMode: .sourceAccurate)
    visitor.walk(expression)
    let references = visitor.nodes.compactMap { node in
        captures[node.baseName.text].map { SwiftReference(node, binding: $0) }
    }
    return SwiftFragment(expression, references: references)
}

func annotation(_ source: String) -> SwiftType {
    let tree = Parser.parse(source: "let value: " + source)
    let declaration = tree.statements.first!.item.as(VariableDeclSyntax.self)!
    return SwiftType(declaration.bindings.first!.typeAnnotation!.type)
}

final class NamedReferences: SyntaxVisitor {
    var nodes: [DeclReferenceExprSyntax] = []
    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
            return .visitChildren
        }
        nodes.append(node)
        return .visitChildren
    }
}
