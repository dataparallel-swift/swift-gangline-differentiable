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

public extension Program {
    /// Prints syntax, binding IDs and declared contracts. This is an inspection
    /// format, not emitted Swift, an execution trace or a versioned SSA graph.
    var prettyPrinted: String {
        form("program \(name)", [
            form("parameters", parameters.map(parameterText)),
            form("storage", storage.map(storageText)),
            form("disjoint-storage", disjointStorage.map { "\($0.first.rawValue) / \($0.second.rawValue): \(evidenceText($0.evidence))" }),
            statementText(body),
        ])
    }
}

private func form(_ name: String, _ children: [String]) -> String {
    guard !children.isEmpty else { return "(\(name))" }
    let indented = children.map { child in
        child.split(separator: "\n", omittingEmptySubsequences: false).map { "  " + $0 }.joined(separator: "\n")
    }.joined(separator: "\n")
    return "(\(name)\n\(indented)\n)"
}

private func bindingText(_ binding: Binding<some Any>) -> String {
    let annotation = binding.type.map { ": " + $0.syntax.trimmedDescription } ?? ""
    return "%\(binding.id.rawValue) \(binding.name)\(annotation)"
}

private func swiftText(_ code: SwiftFragment) -> String {
    let captures = code.references.map { reference in
        let offset = reference.occurrence.positionAfterSkippingLeadingTrivia.utf8Offset
            - code.syntax.positionAfterSkippingLeadingTrivia.utf8Offset
        return "\(reference.occurrence.baseName.text)@\(offset)->%\(reference.binding.rawValue)"
    }
    return form("swift", [code.syntax.trimmedDescription] + (captures.isEmpty ? [] : ["captures: " + captures.joined(separator: ", ")]))
}

private func evidenceText(_ evidence: Evidence) -> String {
    switch evidence {
    case .unknown: "unknown"
    case let .supplied(description): "supplied: " + description
    }
}

private func storageText(_ storage: StorageResource) -> String {
    let provenance = switch storage.provenance {
    case .unknown: "unknown"
    case let .borrowed(id): "borrowed %\(id.rawValue)"
    case let .workspace(id): "workspace %\(id.rawValue)"
    }
    return "$\(storage.id.rawValue) \(storage.name) provenance: \(provenance)"
}

private func regionText(_ region: StorageRegion) -> String {
    let selection: String = switch region.view.selection {
    case .unknown: "unknown"
    case .wholeElements: "whole-elements"
    case let .component(name): "component " + name
    case let .custom(code): swiftText(code)
    }
    return form("region $\(region.storage.rawValue)",
                (region.mapping.map { [swiftText($0)] } ?? ["mapping: unknown"])
                    + ["selection: " + selection, "coverage: " + region.view.coverage.rawValue,
                       "physical-access: " + region.view.physicalAccess.rawValue]
                    + (region.view.retarget.map { [form("retarget", [swiftText($0)])] } ?? ["retarget: unknown"]))
}

private func routingText(_ route: RoutingContract) -> String {
    form("routing", ["key: " + (route.key ?? "unknown"),
                     "bounds: " + evidenceText(route.inBounds),
                     "injectivity: " + evidenceText(route.injective),
                     "coverage: " + route.coverage.rawValue])
}

private func writeText(_ write: StorageWrite) -> String {
    let behavior: String
    switch write.behavior {
    case .initialize: behavior = "initialize"
    case .overwrite: behavior = "overwrite"
    case .accumulate: behavior = "accumulate"
    case let .custom(contract): return form("custom-write", [regionText(write.region), swiftText(contract)])
    }
    return form(behavior, [regionText(write.region)])
}

private func parameterText(_ parameter: Parameter) -> String {
    switch parameter {
    case let .value(binding): bindingText(binding)
    case let .pull(binding): bindingText(binding) + " [pull]"
    case let .push(binding): bindingText(binding) + " [push]"
    }
}

private func expressionText(_ expression: ValueExpression) -> String {
    switch expression {
    case let .reference(id): "%\(id.rawValue)"
    case let .swift(code): swiftText(code)
    }
}

private func expressionText(_ expression: PullExpression) -> String {
    switch expression {
    case let .reference(id): "%\(id.rawValue)"
    case let .endpoint(endpoint):
        form("pull", [swiftText(endpoint.construction)]
            + (endpoint.shape.map { [form("shape", [swiftText($0)])] } ?? [])
            + [form("reads", endpoint.reads.map(regionText))])
    case let .map(source, transform): form("map", [expressionText(source), swiftText(transform)])
    case let .zip(operands): form("zip", operands.map(expressionText))
    case let .gather(source, shape, index, route): form("gather", [expressionText(source), swiftText(shape), swiftText(index), routingText(route)])
    case let .segmentedReduce(source, offsets, initial, combining, semantics):
        form("segmentedReduce", [expressionText(source), form("offsets", [swiftText(offsets)]),
                                 form("initial", [swiftText(initial)]), form("combining", [swiftText(combining)]),
                                 form("semantics", [reductionSemanticsText(semantics)]),
                                 "segment-order: unspecified; associative combine, identity initial"])
    }
}

private func expressionText(_ expression: PushExpression) -> String {
    switch expression {
    case let .reference(id): "%\(id.rawValue)"
    case let .endpoint(endpoint):
        form("push", [swiftText(endpoint.construction)]
            + (endpoint.shape.map { [form("shape", [swiftText($0)])] } ?? [])
            + [form("reads", endpoint.reads.map(regionText)), form("writes", endpoint.writes.map(writeText))])
    case let .contramap(destination, auxiliary, transform):
        form("contramap", [expressionText(destination)] + auxiliary.map(expressionText) + [swiftText(transform)])
    case let .contrazip(operands): form("contrazip", operands.map(expressionText))
    case let .scatter(destination, shape, index, route): form("scatter", [expressionText(destination), swiftText(shape), swiftText(index), routingText(route)])
    }
}

private func initializerText(_ initializer: BindingInitializer) -> (binding: String, value: String) {
    switch initializer {
    case let .value(binding, value): (bindingText(binding), expressionText(value))
    case let .pull(binding, value): (bindingText(binding) + " [pull]", expressionText(value))
    case let .push(binding, value): (bindingText(binding) + " [push]", expressionText(value))
    }
}

private func assignmentText(_ assignment: Assignment) -> String {
    switch assignment {
    case let .value(id, value): form("assign %\(id.rawValue)", [expressionText(value)])
    case let .pull(id, value): form("assign %\(id.rawValue) [pull]", [expressionText(value)])
    case let .push(id, value): form("assign %\(id.rawValue) [push]", [expressionText(value)])
    }
}

private func executionText(_ execution: Execution) -> String {
    let safety = switch execution.accessSafety {
    case .unknown: "unknown"
    case let .serial(evidence): "serial " + evidenceText(evidence)
    case let .independent(evidence): "independent " + evidenceText(evidence)
    }
    return form("execution try=\(execution.tryKind.rawValue) await=\(execution.awaits)", ["access-safety: " + safety, swiftText(execution.backend)]
        + (execution.context.map { [form("context", [swiftText($0)])] } ?? []))
}

private func reductionSemanticsText(_ semantics: ReductionSemantics) -> String {
    switch semantics {
    case .unknown: "unknown"
    case .addition: "addition"
    }
}

private func reductionText(_ reduction: Reduction) -> [String] {
    [form("semantics", [reductionSemanticsText(reduction.semantics)]), expressionText(reduction.source), form("initial", [swiftText(reduction.initial)]),
     form("combining", [swiftText(reduction.combining)]), form("output", [expressionText(reduction.output)]),
     form("scratch", [swiftText(reduction.scratch.value)] + reduction.scratch.regions.map(regionText)),
     executionText(reduction.execution)]
}

private func statementText(_ statement: Statement) -> String {
    switch statement {
    case let .letBinding(initializer, body), let .varBinding(initializer, body):
        let text = initializerText(initializer)
        let keyword = if case .letBinding = statement {
            "let"
        } else {
            "var"
        }
        return form("\(keyword) \(text.binding)", [text.value, statementText(body)])
    case let .assign(assignment): return assignmentText(assignment)
    case let .sequence(statements): return form("sequence", statements.map(statementText))
    case let .conditional(condition, thenBranch, elseBranch):
        return form("conditional", [form("condition", [expressionText(condition)]),
                                    form("then", [statementText(thenBranch)]),
                                    form("else", [statementText(elseBranch)])])
    case let .check(code, reads):
        return form("check", [swiftText(code), form("reads", reads.map(regionText))])
    case let .drain(source, destination, execution):
        return form("drain", [expressionText(source), expressionText(destination), executionText(execution)])
    case let .collective(collective):
        return switch collective {
        case let .reduceTree(reduction): form("reduceTree", reductionText(reduction))
        case let .reduceChunks(reduction, chunkCount):
            form("reduceChunks", reductionText(reduction) + [form("chunkCount", [swiftText(chunkCount)])])
        }
    }
}
