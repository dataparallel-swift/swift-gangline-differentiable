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
import SwiftSyntax
import SwiftSyntaxBuilder

public struct Rejected: Error, CustomStringConvertible {
    public let description: String
    public init(description: String) {
        self.description = description
    }
}

/// Bounded syntactic instrumentation. Swift subsequently checks every closure.
public final class Instrument: SyntaxRewriter {
    public var count = 0
    public var errors: [String] = []
    public var endpointNames: Set<String> = []
    override public init(viewMode: SyntaxTreeViewMode = .sourceAccurate) {
        super.init(viewMode: viewMode)
    }

    override public func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
        let visited = super.visit(node).cast(FunctionCallExprSyntax.self)
        let name = visited.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
            ?? visited.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
        guard ["map", "contramap", "gather", "scatter"].contains(name) else { return ExprSyntax(visited) }
        var arguments = visited.arguments.map { argument in
            var argument = argument
            argument.trailingComma = nil
            return argument.trimmedDescription
        }
        let scalar: String
        let scalarSyntax: Syntax
        if let closure = visited.trailingClosure {
            scalar = closure.trimmedDescription
            scalarSyntax = Syntax(closure)
            arguments.append(["gather", "scatter"].contains(name) ? "index: \(scalar)" : scalar)
        } else {
            // This fixture supports a directly referenced named scalar for map.
            guard name == "map", let last = visited.arguments.last else { return ExprSyntax(visited) }
            scalar = last.expression.trimmedDescription
            scalarSyntax = Syntax(last.expression)
        }
        let references = References(viewMode: .sourceAccurate)
        references.walk(scalarSyntax)
        if !endpointNames.isDisjoint(with: references.names) {
            errors.append("scalar/routing closure reads a raw endpoint; provide an explicit effect contract")
        }
        arguments.append("captureSource: \(String(reflecting: scalar))")
        count += 1
        return ExprSyntax(stringLiteral: "\(visited.calledExpression.trimmedDescription)(\(arguments.joined(separator: ", ")))")
            .with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
    }
}

final class References: SyntaxVisitor {
    var names: Set<String> = []
    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        names.insert(node.baseName.text)
        return .visitChildren
    }
}

public func prepare(_ function: FunctionDeclSyntax) throws -> Instrument {
    guard let body = function.body else { throw Rejected(description: "expected function body") }
    for statement in body.statements {
        if let declaration = statement.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.text == "let" else { throw Rejected(description: "mutable locals unsupported") }
            for binding in declaration.bindings {
                guard binding.pattern.is(IdentifierPatternSyntax.self),
                      let call = binding.initializer?.value.as(FunctionCallExprSyntax.self)
                else {
                    throw Rejected(description: "unsupported local binding: declare scalar captures as kernel parameters")
                }
                let expression = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ?? call.calledExpression
                let name = expression.as(DeclReferenceExprSyntax.self)?.baseName.text
                    ?? expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
                guard ["Shape", "Pull", "Push", "gather", "scatter", "map", "contramap"].contains(name) else {
                    throw Rejected(description: "unsupported local binding: declare scalar captures as kernel parameters")
                }
                if ["Pull", "Push"].contains(name), call.trailingClosure != nil || call.arguments.contains(where: { ["produce", "consume"].contains($0.label?.text) }) {
                    throw Rejected(description: "raw Pull/Push closure requires explicit effect and derivative contract")
                }
            }
        } else if statement.item.as(FunctionCallExprSyntax.self)?.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text != "drain" {
            throw Rejected(description: "unsupported kernel statement; host control flow not implemented")
        }
    }
    let instrument = Instrument()
    instrument.endpointNames = Set(function.signature.parameterClause.parameters.filter {
        $0.type.trimmedDescription.contains("BufferPointer")
    }.map { ($0.secondName ?? $0.firstName).text })
    return instrument
}
