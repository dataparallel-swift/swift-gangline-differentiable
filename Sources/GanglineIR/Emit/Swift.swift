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

import SwiftSyntax

public enum SwiftEmissionError: Error, Equatable {
    case parameterMismatch
    case unsupportedReturnType
    case unsupportedFunctionEffect(String)
    case unsupportedCombinator(String)
    case missingBinding(SymbolID)
}

public extension NormalizedProgram {
    /// Returns Swift for a Void function with the supplied declaration and a
    /// body generated from this program.
    ///
    /// The declaration supplies parameter types, external labels, attributes,
    /// generic constraints and effects. Its local parameter names and order must
    /// match the program. Compile the result alongside the imports, types and
    /// helpers referenced by the declaration and its body.
    ///
    /// - Throws: A SwiftEmissionError for an unsupported declaration or operation,
    ///   or when the emitter cannot find a binding required by a Swift fragment.
    func swiftFunction(in declaration: FunctionDeclSyntax) throws -> String {
        try SwiftEmitter(program: self, declaration: declaration).run()
    }
}

private final class ReferenceRewriter: SyntaxRewriter {
    let replacements: [SyntaxIdentifier: String]

    init(_ replacements: [SyntaxIdentifier: String]) {
        self.replacements = replacements
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> ExprSyntax {
        guard let name = replacements[node.id] else { return ExprSyntax(node) }
        var result = node
        result.baseName = .identifier(name, leadingTrivia: node.baseName.leadingTrivia,
                                      trailingTrivia: node.baseName.trailingTrivia)
        return ExprSyntax(result)
    }
}

private final class SwiftEmitter {
    let program: NormalizedProgram
    let declaration: FunctionDeclSyntax
    var names: [SymbolID: String] = [:]
    var occupied: Set<String> = []
    var reserved: Set<String> = []
    var nextName = 0
    var collecting = true

    init(program: NormalizedProgram, declaration: FunctionDeclSyntax) {
        self.program = program
        self.declaration = declaration
    }

    func metadata(_ parameter: Parameter) -> (SymbolID, String, SwiftType?) {
        switch parameter {
        case let .value(b): (b.id.symbol, b.name, b.type)
        case let .pull(b): (b.id.symbol, b.name, b.type)
        case let .push(b): (b.id.symbol, b.name, b.type)
        }
    }

    func reserve(_ syntax: some SyntaxProtocol) {
        for token in syntax.tokens(viewMode: .sourceAccurate) {
            let spelling = String(token.text.filter { $0 != "`" })
            reserved.insert(spelling)
            occupied.insert(spelling)
        }
    }

    func fresh() -> String {
        while true {
            let name = "__gangline\(nextName)"
            nextName += 1
            if occupied.insert(name).inserted {
                return name
            }
        }
    }

    func name(_ id: SymbolID) throws -> String {
        guard let name = names[id] else { throw SwiftEmissionError.missingBinding(id) }
        return name
    }

    func fragment(_ code: SwiftFragment) throws -> String {
        if collecting {
            reserve(code.syntax)
        }
        let replacements = try Dictionary(uniqueKeysWithValues: code.references.map {
            try ($0.occurrence.id, name($0.binding.symbol))
        })
        return ReferenceRewriter(replacements).rewrite(code.syntax).trimmedDescription
    }

    func run() throws -> String {
        let parameters = declaration.signature.parameterClause.parameters
        guard parameters.count == program.parameters.count else { throw SwiftEmissionError.parameterMismatch }
        if let result = declaration.signature.returnClause?.type.trimmedDescription,
           result != "Void", result != "()"
        {
            throw SwiftEmissionError.unsupportedReturnType
        }
        if declaration.signature.effectSpecifiers?.throwsClause?.throwsSpecifier.text == "rethrows" {
            throw SwiftEmissionError.unsupportedFunctionEffect("rethrows")
        }
        reserve(declaration)
        // Reserve every original token before choosing any generated identifier.
        // This includes closure locals/capture aliases, globals and type syntax.
        reserveTypes(program.body)
        for (parameter, syntax) in zip(program.parameters, parameters) {
            let (id, expected, _) = metadata(parameter)
            let token = syntax.secondName ?? syntax.firstName
            guard String(token.text.filter { $0 != "`" }) == expected,
                  token.text != "_" else { throw SwiftEmissionError.parameterMismatch }
            names[id] = token.text
        }
        let parameterNames = names
        // A dry lowering gathers fragment tokens before final name selection.
        // This traverses syntax only; it never executes a supplied Swift fragment.
        _ = try region(program.body)
        names = parameterNames
        occupied = reserved
        nextName = 0
        collecting = false
        let body = try region(program.body)
        var signature = declaration
        signature.body = nil
        return signature.trimmedDescription + " {\n" + indent(body) + "\n}\n"
    }

    func reserveTypes(_ region: NormalizedRegion) {
        for operation in region.operations {
            switch operation.kind {
            case let .binding(b):
                let p: Parameter = switch b {
                case let .value(binding, _): .value(binding)
                case let .pull(binding, _): .pull(binding)
                case let .push(binding, _): .push(binding)
                }
                if let type = metadata(p).2 {
                    reserve(type.syntax)
                }
            case let .conditional(_, yes, no, joins, _):
                for join in joins {
                    if let type = metadata(join.result).2 {
                        reserve(type.syntax)
                    }
                }
                reserveTypes(yes)
                reserveTypes(no)
            default: break
            }
        }
    }

    func define(_ parameter: Parameter, value: String) -> String {
        let (id, _, type) = metadata(parameter)
        let identifier = fresh()
        names[id] = identifier
        return "let " + identifier + (type.map { ": " + $0.syntax.trimmedDescription } ?? "") + " = " + value
    }

    func region(_ region: NormalizedRegion) throws -> String {
        try region.operations.map { operation in
            switch operation.kind {
            case let .binding(binding):
                switch binding {
                case let .value(b, e): return try define(.value(b), value: value(e))
                case let .pull(b, e): return try define(.pull(b), value: pull(e))
                case let .push(b, e): return try define(.push(b), value: push(e))
                }
            case let .check(code, _): return try fragment(code)
            case let .terminal(terminal, _): return try emit(terminal)
            case let .conditional(condition, yes, no, joins, _):
                let predicate = try value(condition)
                var yesBody = try self.region(yes)
                var noBody = try self.region(no)
                if joins.isEmpty {
                    return "if " + predicate + " {\n" + indent(yesBody) + "\n} else {\n" + indent(noBody) + "\n}"
                }
                // An immediately invoked closure returns selected region results.
                // Swift infers their types; no mutable phi temporaries leak into
                // @Sendable combinator closures. Storage joins emit no code.
                func result(_ ids: [SymbolID]) throws -> String {
                    let values = try ids.map { try name($0) }
                    return values.count == 1 ? values[0] : "(" + values.joined(separator: ", ") + ")"
                }
                try yesBody += "\nreturn " + result(joins.map(\.thenValue))
                try noBody += "\nreturn " + result(joins.map(\.elseValue))
                let temporary = fresh()
                let effects = declaration.signature.effectSpecifiers
                let isAsync = effects?.asyncSpecifier != nil
                let throwsClause = effects?.throwsClause?.trimmedDescription
                let prefix = (throwsClause == nil ? "" : "try ") + (isAsync ? "await " : "")
                let closureEffects = (isAsync ? " async" : "") + (throwsClause.map { " " + $0 } ?? "")
                let branch = "if " + predicate + " {\n" + indent(yesBody) + "\n} else {\n" + indent(noBody) + "\n}"
                var output = "let " + temporary + " = " + prefix + "{ ()" + closureEffects + " in\n" + indent(branch) + "\n}()"
                for (index, join) in joins.enumerated() {
                    output += "\n" + define(join.result, value: temporary + (joins.count == 1 ? "" : ".\(index)"))
                }
                return output
            }
        }.joined(separator: "\n")
    }

    func value(_ expression: ValueExpression) throws -> String {
        switch expression {
        case let .reference(id): try name(id.symbol)
        case let .swift(code): try fragment(code)
        }
    }

    func pull(_ expression: PullExpression) throws -> String {
        switch expression {
        case let .reference(id): return try name(id.symbol)
        case let .endpoint(e): return try fragment(e.construction)
        case let .map(source, transform): return try "(" + pull(source) + ").map(" + fragment(transform) + ")"
        case let .zip(sources):
            guard (2 ... 3).contains(sources.count) else { throw SwiftEmissionError.unsupportedCombinator("zip arity") }
            return try "zip(" + sources.map(pull).joined(separator: ", ") + ")"
        case let .gather(source, shape, index, _):
            return try "gather(" + pull(source) + ", shape: " + fragment(shape) + ", index: " + fragment(index) + ")"
        case .segmentedReduce:
            throw SwiftEmissionError.unsupportedCombinator("segmentedReduce is not available in upstream Gangline")
        }
    }

    func push(_ expression: PushExpression) throws -> String {
        switch expression {
        case let .reference(id): return try name(id.symbol)
        case let .endpoint(e): return try fragment(e.construction)
        case let .contramap(destination, auxiliary, transform):
            guard auxiliary.count <= 2 else { throw SwiftEmissionError.unsupportedCombinator("contramap auxiliary arity") }
            let arguments = try auxiliary.map(pull)
            let with = arguments.isEmpty ? "" : "with: " + arguments.joined(separator: ", ") + ", "
            return try "(" + push(destination) + ").contramap(" + with + fragment(transform) + ")"
        case let .contrazip(destinations):
            guard (2 ... 3).contains(destinations.count) else { throw SwiftEmissionError.unsupportedCombinator("contrazip arity") }
            return try "contrazip(" + destinations.map(push).joined(separator: ", ") + ")"
        case let .scatter(destination, shape, index, _):
            return try "scatter(into: " + push(destination) + ", shape: " + fragment(shape) + ", index: " + fragment(index) + ")"
        }
    }

    func execution(_ execution: Execution) throws -> (prefix: String, arguments: String) {
        let prefix = switch execution.tryKind {
        case .none: ""
        case .propagate: "try "
        case .optional: "try? "
        case .forced: "try! "
        }
        var arguments = try "using: " + fragment(execution.backend)
        if let context = execution.context {
            arguments += try ", with: " + fragment(context)
        }
        return (prefix + (execution.awaits ? "await " : ""), arguments)
    }

    func emit(_ terminal: Terminal) throws -> String {
        switch terminal {
        case let .drain(source, destination, e):
            let call = try execution(e)
            // Push.drain evaluates the destination expression before its source,
            // matching the upstream-only reference programs.
            return try call.prefix + "(" + push(destination) + ").drain(from: " + pull(source) + ", " + call.arguments + ")"
        case let .reduceTree(r): return try reduce(r, method: "reduceTree", extra: "")
        case let .reduceChunks(r, chunks): return try reduce(r, method: "reduceChunks", extra: ", chunkCount: " + fragment(chunks))
        }
    }

    func reduce(_ r: Reduction, method: String, extra: String) throws -> String {
        let call = try execution(r.execution)
        return try call.prefix + "(" + pull(r.source) + ")." + method + "(" + fragment(r.initial) + ", " + fragment(r.combining)
            + ", into: " + push(r.output) + ", scratch: " + fragment(r.scratch.value) + extra + ", " + call.arguments + ")"
    }

    func indent(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + $0 }.joined(separator: "\n")
    }
}
