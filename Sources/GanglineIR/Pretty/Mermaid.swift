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
    /// A compact network diagram showing storage, combinators and terminals.
    /// Immutable network aliases are collapsed. Scalar captures, workspace,
    /// backend metadata, terminal-to-terminal order edges and endpoint construction
    /// details are omitted; use
    /// mermaidDetailedDiagram for those. Storage remains unversioned and terminal
    /// regions do not establish fusion. Mutable handles remain unresolved.
    var mermaidDiagram: String {
        var writer = MermaidWriter(detailed: false)
        return writer.render(self)
    }

    /// Mermaid flowchart source for lazy pipelines, terminal regions, lexical
    /// handle sharing, declared storage access and source execution order.
    ///
    /// Labels abbreviate Swift syntax. Unused parameters and storage-handle
    /// construction captures already represented by declared accesses are omitted.
    /// Storage is unversioned and mutable handle
    /// uses are not resolved to assignments. Terminal boxes group inline syntax;
    /// they do not establish fusion, parallel safety or a backend launch count.
    /// The program should satisfy validateStructure(); this printer does not
    /// validate it, execute fragments or infer hidden effects.
    var mermaidDetailedDiagram: String {
        var writer = MermaidWriter(detailed: true)
        return writer.render(self)
    }
}

public extension NormalizedProgram {
    /// A compact SSA view with immutable bindings, terminal-time storage versions
    /// and structured branch joins. Versions denote contents, not allocated copies.
    /// Terminal boxes show inline syntax, not proven fusion or backend launches.
    var mermaidDiagram: String {
        var writer = MermaidWriter(detailed: false, normalized: true)
        return writer.render(self)
    }

    /// Adds scalar captures, view/routing labels and recorded operation dependencies
    /// to the SSA diagram. Conditional entry and completion remain distinct;
    /// branch joins select the executed arm rather than evaluating both arms.
    /// Labels abbreviate syntax/contracts; prettyPrinted retains the full detail.
    var mermaidDetailedDiagram: String {
        var writer = MermaidWriter(detailed: true, normalized: true)
        return writer.render(self)
    }
}

private struct MermaidFlow {
    var entry: String?
    var exit: String?
}

private struct MermaidWriter {
    let detailed: Bool
    var normalized = false
    var versions: Set<StorageVersion> = []
    var operationFlows: [OperationID: MermaidFlow] = [:]
    var dependencies: [(OperationID, Dependency)] = []
    var aliases: [SymbolID: String] = [:]
    var usedStorage: Set<StorageID> = []
    var lines: [String] = ["flowchart TB"]
    var edges: [String] = []
    var depth = 1
    var nextNode = 0
    var nextGroup = 0
    var nextTerminal = 0
    var terminalNodes: Set<String> = []
    var referencedSymbols: Set<SymbolID> = []
    var storageHandles: [StorageID: ValueID] = [:]

    mutating func line(_ text: String) {
        lines.append(String(repeating: "  ", count: depth) + text)
    }

    mutating func group(_ label: String) {
        line("subgraph g\(nextGroup)[\"\(escaped(label))\"]")
        nextGroup += 1
        depth += 1
    }

    mutating func endGroup() {
        depth -= 1
        line("end")
    }

    mutating func node(_ label: [String], style: String) -> String {
        let id = "n\(nextNode)"
        nextNode += 1
        declare(id, label: label, style: style)
        return id
    }

    mutating func declare(_ id: String, label: [String], style: String) {
        line("\(id)[\"\(label.map(escaped).joined(separator: "<br/>"))\"]:::\(style)")
    }

    mutating func edge(_ from: String, _ to: String, _ label: String, kind: String = "-->") {
        // Terminal numbers retain source traversal order without forcing
        // otherwise independent pipelines into a vertical control-flow chain.
        if !detailed, label == "next", terminalNodes.contains(from), terminalNodes.contains(to) {
            return
        }
        if !detailed, !normalized, kind == "-->" {
            edges.append("  \(from) --> \(to)")
        } else {
            edges.append("  \(from) \(kind)|\"\(escaped(label))\"| \(to)")
        }
    }

    mutating func captures(_ fragment: SwiftFragment, at node: String, role: String = "capture", excluding: Set<ValueID> = []) {
        guard detailed else { return }
        let ids = Set(fragment.references.map(\.binding)).sorted { $0.rawValue < $1.rawValue }
        for id in ids where !excluding.contains(id) {
            referencedSymbols.insert(id.symbol)
            edge(symbol(id.symbol), node, role, kind: "-.->")
        }
    }

    mutating func parameter(_ parameter: Parameter, role: String = "parameter") {
        switch parameter {
        case let .value(binding): declare(symbol(binding.id.symbol), label: ["%\(binding.id.rawValue) \(binding.name)", "value \(role)"], style: "binding")
        case let .pull(binding): declare(symbol(binding.id.symbol), label: ["%\(binding.id.rawValue) \(binding.name)", "Pull \(role)"], style: "binding")
        case let .push(binding): declare(symbol(binding.id.symbol), label: ["%\(binding.id.rawValue) \(binding.name)", "Push \(role)"], style: "binding")
        }
    }

    mutating func render(_ program: Program) -> String {
        line("%% Structural source view; no SSA versions or inferred fusion.")
        for resource in program.storage {
            switch resource.provenance {
            case .unknown: break
            case let .borrowed(id), let .workspace(id): storageHandles[resource.id] = id
            }
        }
        if detailed {
            group("Program: " + program.name)
        }
        if detailed {
            let entry = node(["entry"], style: "control")
            let flow = statement(program.body)
            let done = node(["done"], style: "control")
            edge(entry, flow.entry ?? done, "next", kind: "==>")
            if let last = flow.exit {
                edge(last, done, "next", kind: "==>")
            }
        } else {
            _ = statement(program.body)
        }
        if detailed {
            endGroup()
        }
        if !program.storage.isEmpty {
            if detailed {
                group("Storage (unversioned)")
            }
            for resource in program.storage where detailed || usedStorage.contains(resource.id) {
                var label = [detailed ? "$\(resource.id.rawValue) \(resource.name)" : resource.name]
                if detailed {
                    switch resource.provenance {
                    case .unknown: break
                    case let .borrowed(id): label.append("borrowed %\(id.rawValue)")
                    case let .workspace(id): label.append("workspace %\(id.rawValue)")
                    }
                }
                declare(storage(resource.id), label: label, style: "storage")
            }
            if detailed {
                endGroup()
            }
        }
        let usedParameters = program.parameters.filter { parameter in
            switch parameter {
            case let .value(binding): referencedSymbols.contains(binding.id.symbol)
            case let .pull(binding): referencedSymbols.contains(binding.id.symbol)
            case let .push(binding): referencedSymbols.contains(binding.id.symbol)
            }
        }
        if !usedParameters.isEmpty {
            group("Parameters")
            for value in usedParameters {
                parameter(value)
            }
            endGroup()
        }
        if detailed {
            _ = node(["Solid: pipelines", "Dotted: refs / access", "Thick: execution order", "T boxes: inline syntax", "not proven fusion"], style: "legend")
        }
        return finish()
    }

    mutating func finish() -> String {
        lines += edges
        line("classDef binding fill:#edf2fa,stroke:#64748b,color:#172033")
        line("classDef storage fill:#fef3c7,stroke:#a16207,color:#422006")
        line("classDef lazy fill:#dcfce7,stroke:#15803d,color:#052e16")
        line("classDef terminal fill:#dbeafe,stroke:#1d4ed8,stroke-width:3px,color:#172554")
        line("classDef control fill:#f3e8ff,stroke:#7e22ce,color:#3b0764")
        line("classDef check fill:#ffedd5,stroke:#c2410c,color:#431407")
        line("classDef legend fill:#f8fafc,stroke:#94a3b8,color:#334155")
        return lines.joined(separator: "\n") + "\n"
    }

    mutating func value(_ expression: ValueExpression) -> String {
        switch expression {
        case let .reference(id):
            referencedSymbols.insert(id.symbol)
            return symbol(id.symbol)
        case let .swift(code):
            let result = node(["Swift", short(code)], style: "binding")
            captures(code, at: result)
            return result
        }
    }

    mutating func use(_ id: Reference<some Any>, kind: String) -> String {
        if !detailed, let alias = aliases[id.symbol] {
            return alias
        }
        referencedSymbols.insert(id.symbol)
        let result = node(["use \(kind) %\(id.rawValue)"], style: "lazy")
        edge(symbol(id.symbol), result, "handle", kind: "-.->")
        return result
    }

    /// These handles already have explicit storage-access edges at this endpoint.
    /// Suppression is local: other scalar uses of the same parameter stay visible.
    func handles(_ regions: [StorageRegion]) -> Set<ValueID> {
        Set(regions.compactMap { storageHandles[$0.storage] })
    }

    mutating func reads(_ regions: [StorageRegion], at node: String, role: String = "read") {
        guard !normalized else { return }
        for region in regions {
            usedStorage.insert(region.storage)
            edge(storage(region.storage), node, role + view(region), kind: "-.->")
        }
    }

    mutating func pull(_ expression: PullExpression) -> String {
        switch expression {
        case let .reference(id): return use(id, kind: "Pull")
        case let .endpoint(endpoint):
            if !detailed, !normalized, endpoint.reads.count == 1 {
                let id = endpoint.reads[0].storage
                usedStorage.insert(id)
                return storage(id)
            }
            let result = node(["Pull", short(endpoint.construction)], style: "lazy")
            captures(endpoint.construction, at: result, role: "construction capture", excluding: handles(endpoint.reads))
            if let shape = endpoint.shape {
                captures(shape, at: result, role: "shape")
            }
            reads(endpoint.reads, at: result, role: "read when produced")
            return result
        case let .map(source, transform):
            let input = pull(source)
            let result = node(["map", short(transform)], style: "lazy")
            edge(input, result, "values")
            captures(transform, at: result)
            return result
        case let .zip(operands):
            let inputs = operands.map { pull($0) }
            let result = node(["zip"], style: "lazy")
            for (index, input) in inputs.enumerated() {
                edge(input, result, "\(index)")
            }
            return result
        case let .gather(source, shape, index, routing):
            let input = pull(source)
            let result = node(["gather" + (routing.key.map { " [\($0)]" } ?? ""), short(index)], style: "lazy")
            edge(input, result, "values")
            captures(index, at: result, role: "route")
            captures(shape, at: result, role: "shape")
            return result
        case let .segmentedReduce(source, offsets, initial, combining, _):
            let input = pull(source)
            let result = node(["segmentedReduce (lazy)", "offsets: " + short(offsets), "initial: " + short(initial), "combine: " + short(combining)], style: "lazy")
            edge(input, result, "values")
            captures(offsets, at: result, role: "offsets")
            captures(initial, at: result, role: "initial")
            captures(combining, at: result)
            return result
        }
    }

    mutating func push(_ expression: PushExpression) -> String {
        switch expression {
        case let .reference(id): return use(id, kind: "Push")
        case let .endpoint(endpoint):
            if !detailed, !normalized, endpoint.reads.isEmpty, endpoint.writes.count == 1,
               isSimpleWrite(endpoint.writes[0].behavior)
            {
                let id = endpoint.writes[0].region.storage
                usedStorage.insert(id)
                return storage(id)
            }
            let result = node(["Push", short(endpoint.construction)], style: "lazy")
            captures(endpoint.construction, at: result, role: "construction capture", excluding: handles(endpoint.reads + endpoint.writes.map(\.region)))
            if let shape = endpoint.shape {
                captures(shape, at: result, role: "shape")
            }
            reads(endpoint.reads, at: result, role: "read when consumed")
            for write in endpoint.writes where !normalized {
                usedStorage.insert(write.region.storage)
                let behavior: String
                switch write.behavior {
                case .initialize: behavior = "initialize"
                case .overwrite: behavior = "overwrite"
                case .accumulate:
                    behavior = "accumulate"
                    reads([write.region], at: result, role: "read old")
                case .custom: behavior = "custom write"
                }
                edge(result, storage(write.region.storage), behavior + view(write.region), kind: "-.->")
            }
            return result
        case let .contramap(destination, auxiliary, transform):
            let result = node(["contramap", short(transform)], style: "lazy")
            for (index, source) in auxiliary.enumerated() {
                let input = pull(source)
                edge(input, result, "auxiliary \(index)")
            }
            let output = push(destination)
            edge(result, output, "values")
            captures(transform, at: result)
            return result
        case let .contrazip(operands):
            let result = node(["contrazip"], style: "lazy")
            for (index, operand) in operands.enumerated() {
                let output = push(operand)
                edge(result, output, "\(index)")
            }
            return result
        case let .scatter(destination, shape, index, routing):
            let result = node(["scatter" + (routing.key.map { " [\($0)]" } ?? ""), short(index)], style: "lazy")
            let output = push(destination)
            edge(result, output, "routed values")
            captures(index, at: result, role: "route")
            captures(shape, at: result, role: "shape")
            return result
        }
    }

    mutating func initialize(_ initializer: BindingInitializer, mutable: Bool) -> String {
        switch initializer {
        case let .value(binding, expression):
            let input = value(expression)
            return bind(binding, input: input, kind: "value", mutable: mutable)
        case let .pull(binding, expression):
            let input = pull(expression)
            return bind(binding, input: input, kind: "Pull handle", mutable: mutable)
        case let .push(binding, expression):
            let input = push(expression)
            return bind(binding, input: input, kind: "Push handle", mutable: mutable)
        }
    }

    mutating func bind(_ binding: Binding<some Any>, input: String, kind: String, mutable: Bool) -> String {
        let id = symbol(binding.id.symbol)
        if !detailed, !normalized, !mutable, kind != "value" {
            aliases[binding.id.symbol] = input
            return input
        }
        declare(id, label: ["\(mutable ? "var" : "let") %\(binding.id.rawValue) \(binding.name)", kind], style: "binding")
        edge(input, id, "defines", kind: "-.->")
        return id
    }

    mutating func assignment(_ assignment: Assignment) -> String {
        let input: String
        let target: SymbolID
        switch assignment {
        case let .value(id, expression): input = value(expression); target = id.symbol
        case let .pull(id, expression): input = pull(expression); target = id.symbol
        case let .push(id, expression): input = push(expression); target = id.symbol
        }
        let result = node(["assign %\(target.rawValue)"], style: "binding")
        edge(input, result, "new value / handle", kind: "-.->")
        edge(result, symbol(target), "sets", kind: "-.->")
        return result
    }

    mutating func terminal(_ name: String, execution: Execution, details: [String] = []) -> String {
        nextTerminal += 1
        group(detailed ? "T\(nextTerminal): \(name) — inline pipeline syntax" : "T\(nextTerminal): \(name)")
        let result = node(["T\(nextTerminal) \(name)"] + (detailed ? ["backend: " + short(execution.backend), "try=\(execution.tryKind.rawValue), await=\(execution.awaits)"] + details : []), style: "terminal")
        terminalNodes.insert(result)
        captures(execution.backend, at: result, role: "backend")
        if let context = execution.context {
            captures(context, at: result, role: "context")
        }
        return result
    }

    mutating func reduction(_ reduction: Reduction, name: String, chunks: SwiftFragment? = nil) -> MermaidFlow {
        let call = terminal(name, execution: reduction.execution,
                            details: ["initial: " + short(reduction.initial), "combine: " + short(reduction.combining)]
                                + (chunks.map { ["chunks: " + short($0)] } ?? []))
        let input = pull(reduction.source)
        let output = push(reduction.output)
        edge(input, call, "values")
        edge(call, output, "result")
        captures(reduction.initial, at: call, role: "initial")
        captures(reduction.combining, at: call, role: "combine")
        captures(reduction.scratch.value, at: call, role: "workspace", excluding: handles(reduction.scratch.regions))
        if let chunks {
            captures(chunks, at: call, role: "chunk count")
        }
        for region in reduction.scratch.regions where detailed && !normalized {
            reads([region], at: call, role: "workspace")
            edge(call, storage(region.storage), "clobber workspace" + view(region), kind: "-.->")
        }
        endGroup()
        return MermaidFlow(entry: call, exit: call)
    }

    mutating func nonempty(_ body: Statement) -> MermaidFlow {
        let flow = statement(body)
        if flow.entry != nil {
            return flow
        }
        let empty = node(["empty"], style: "control")
        return MermaidFlow(entry: empty, exit: empty)
    }

    mutating func statement(_ statement: Statement) -> MermaidFlow {
        switch statement {
        case let .letBinding(initializer, body), let .varBinding(initializer, body):
            let mutable = if case .varBinding = statement {
                true
            } else {
                false
            }
            let binding = initialize(initializer, mutable: mutable)
            if !detailed, !mutable {
                switch initializer {
                case .pull, .push: return self.statement(body)
                case .value: break
                }
            }
            let continuation = self.statement(body)
            if let next = continuation.entry {
                edge(binding, next, "next", kind: "==>")
            }
            return MermaidFlow(entry: binding, exit: continuation.exit ?? binding)
        case let .assign(update):
            let result = assignment(update)
            return MermaidFlow(entry: result, exit: result)
        case let .sequence(statements):
            var result = MermaidFlow()
            for child in statements {
                let next = self.statement(child)
                if let exit = result.exit, let entry = next.entry {
                    edge(exit, entry, "next", kind: "==>")
                }
                result.entry = result.entry ?? next.entry
                result.exit = next.exit ?? result.exit
            }
            return result
        case let .conditional(condition, thenBranch, elseBranch):
            let predicate = value(condition)
            let branch = node(["if"], style: "control")
            edge(predicate, branch, "condition")
            group("then")
            let yes = nonempty(thenBranch)
            endGroup()
            group("else")
            let no = nonempty(elseBranch)
            endGroup()
            let join = node(["control join (not SSA)"], style: "control")
            edge(branch, yes.entry!, "true", kind: "==>")
            edge(branch, no.entry!, "false", kind: "==>")
            edge(yes.exit!, join, "continue", kind: "==>")
            edge(no.exit!, join, "continue", kind: "==>")
            return MermaidFlow(entry: branch, exit: join)
        case let .check(code, regions):
            let result = node(["check", short(code)], style: "check")
            captures(code, at: result)
            reads(regions, at: result, role: "validation read")
            return MermaidFlow(entry: result, exit: result)
        case let .terminal(value): return networkTerminal(value)
        }
    }

    mutating func networkTerminal(_ value: Terminal) -> MermaidFlow {
        switch value {
        case let .drain(source, destination, execution):
            let call = terminal("drain", execution: execution)
            let input = pull(source)
            let output = push(destination)
            edge(input, call, "values")
            edge(call, output, "values")
            endGroup()
            return MermaidFlow(entry: call, exit: call)
        case let .reduceTree(value): return reduction(value, name: "reduceTree")
        case let .reduceChunks(value, chunks): return reduction(value, name: "reduceChunks", chunks: chunks)
        }
    }
}

private extension MermaidWriter {
    mutating func render(_ program: NormalizedProgram) -> String {
        line("%% SSA view; logical versions do not allocate buffers. No inferred fusion.")
        for resource in program.storage {
            switch resource.provenance {
            case .unknown: break
            case let .borrowed(id), let .workspace(id): storageHandles[resource.id] = id
            }
        }
        group("SSA: " + program.name)
        _ = region(program.body)
        endGroup()
        for version in program.finalStorage {
            _ = storageVersion(version)
        }
        group("Storage versions (same physical resources)")
        let names = Dictionary(uniqueKeysWithValues: program.storage.map { ($0.id, $0.name) })
        let final = Set(program.finalStorage)
        for version in versions.sorted(by: {
            ($0.storage.rawValue, $0.generation) < ($1.storage.rawValue, $1.generation)
        }) {
            let name = names[version.storage] ?? "$\(version.storage.rawValue)"
            declare(versionID(version), label: ["\(name).v\(version.generation)"]
                + (detailed ? ["$\(version.storage.rawValue)"] : [])
                + (final.contains(version) ? ["final"] : []), style: "storage")
        }
        endGroup()
        let parameters = program.parameters.filter { parameter in
            switch parameter {
            case let .value(binding): referencedSymbols.contains(binding.id.symbol)
            case let .pull(binding): referencedSymbols.contains(binding.id.symbol)
            case let .push(binding): referencedSymbols.contains(binding.id.symbol)
            }
        }
        if !parameters.isEmpty {
            group("Parameters")
            for item in parameters {
                parameter(item)
            }
            endGroup()
        }
        if detailed {
            for (target, dependency) in dependencies {
                guard let sourceFlow = operationFlows[dependency.operation],
                      let targetNode = operationFlows[target]?.entry,
                      let sourceNode = dependency.kind == .entry ? sourceFlow.entry : sourceFlow.exit
                else { continue }
                edge(sourceNode, targetNode, dependency.kind.rawValue, kind: "-.->")
            }
            _ = node(["Solid: values / versioned effects", "Dotted: captures / recorded dependencies",
                      "Thick: branch control", "Versions are contents, not copies", "T boxes: not proven fusion"], style: "legend")
        }
        return finish()
    }

    mutating func storageVersion(_ version: StorageVersion) -> String {
        versions.insert(version)
        return versionID(version)
    }

    mutating func versionedRead(_ read: VersionedRead, at target: String) {
        let source = storageVersion(read.version)
        edge(source, target, read.reason.rawValue + (detailed ? view(read.region) + routes(read.routing) : ""))
    }

    mutating func effects(_ effects: TerminalEffects, at target: String) {
        for read in effects.reads {
            versionedRead(read, at: target)
        }
        for write in effects.writes {
            // The preceding version is not itself a value input for a full kill.
            // Accumulation and preservation reads are already explicit in effects.
            let result = storageVersion(write.result)
            let behavior = switch write.behavior {
            case .initialize: "initialize"
            case .overwrite: "overwrite"
            case .accumulate: "accumulate"
            case .custom: "custom"
            }
            var label = behavior
            if write.killsPrevious {
                label += " (kills old contents)"
            }
            if write.conditional {
                label += " (possible write)"
            }
            if detailed {
                label += view(write.region) + routes(write.routing)
            }
            edge(target, result, label)
        }
    }

    mutating func region(_ region: NormalizedRegion) -> MermaidFlow {
        var result = MermaidFlow()
        for operation in region.operations {
            let flow: MermaidFlow
            switch operation.kind {
            case let .binding(initializer):
                let binding = initialize(initializer, mutable: false)
                flow = MermaidFlow(entry: binding, exit: binding)
            case let .check(code, reads):
                let check = node(["@\(operation.id.rawValue) check", short(code)], style: "check")
                captures(code, at: check)
                for read in reads {
                    versionedRead(read, at: check)
                }
                flow = MermaidFlow(entry: check, exit: check)
            case let .terminal(terminal, effects):
                flow = networkTerminal(terminal)
                self.effects(effects, at: flow.entry!)
            case let .conditional(condition, yes, no, bindings, storage):
                let predicate = value(condition)
                let branch = node(["@\(operation.id.rawValue) if"], style: "control")
                edge(predicate, branch, "condition")
                group("then @\(operation.id.rawValue)")
                let thenFlow = nonemptyRegion(yes)
                endGroup()
                group("else @\(operation.id.rawValue)")
                let elseFlow = nonemptyRegion(no)
                endGroup()
                let join = node(["@\(operation.id.rawValue) completion", "selected arm"], style: "control")
                edge(branch, thenFlow.entry!, "true", kind: "==>")
                edge(branch, elseFlow.entry!, "false", kind: "==>")
                edge(thenFlow.exit!, join, "continue", kind: "==>")
                edge(elseFlow.exit!, join, "continue", kind: "==>")
                for binding in bindings {
                    parameter(binding.result, role: "join")
                    referencedSymbols.insert(binding.thenValue)
                    referencedSymbols.insert(binding.elseValue)
                    let id: SymbolID = switch binding.result {
                    case let .value(value): value.id.symbol
                    case let .pull(value): value.id.symbol
                    case let .push(value): value.id.symbol
                    }
                    edge(symbol(binding.thenValue), symbol(id), "then binding")
                    edge(symbol(binding.elseValue), symbol(id), "else binding")
                    edge(join, symbol(id), "select binding", kind: "-.->")
                }
                for storage in storage {
                    let target = storageVersion(storage.result)
                    let thenValue = storageVersion(storage.thenValue)
                    let elseValue = storageVersion(storage.elseValue)
                    edge(thenValue, target, "then contents")
                    edge(elseValue, target, "else contents")
                    edge(join, target, "select contents", kind: "-.->")
                }
                flow = MermaidFlow(entry: branch, exit: join)
            }
            operationFlows[operation.id] = flow
            dependencies += operation.dependencies.map { (operation.id, $0) }
            result.entry = result.entry ?? flow.entry
            result.exit = flow.exit
        }
        return result
    }

    mutating func nonemptyRegion(_ region: NormalizedRegion) -> MermaidFlow {
        let flow = self.region(region)
        if flow.entry != nil {
            return flow
        }
        let empty = node(["empty"], style: "control")
        return MermaidFlow(entry: empty, exit: empty)
    }
}

private func versionID(_ version: StorageVersion) -> String {
    storage(version.storage) + "_v" + identifier(version.generation)
}

private func routes(_ routing: [RoutingContract]) -> String {
    routing.map { " via " + ($0.key ?? "unknown route") }.joined()
}

private func short(_ fragment: SwiftFragment) -> String {
    let compact = fragment.syntax.trimmedDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return compact.count > 90 ? String(compact.prefix(89)) + "…" : compact
}

private func escaped(_ text: String) -> String {
    text.unicodeScalars.map { scalar -> String in
        switch scalar.value {
        case 34, 35, 38, 60, 62, 92, 96, 124: "#\(scalar.value);"
        case 0 ... 31, 127: " "
        default: String(scalar)
        }
    }.joined()
}

private func symbol(_ id: SymbolID) -> String {
    "b_" + identifier(id.rawValue)
}

private func storage(_ id: StorageID) -> String {
    "s_" + identifier(id.rawValue)
}

private func identifier(_ value: Int) -> String {
    value < 0 ? "m" + String(String(value).dropFirst()) : String(value)
}

private func view(_ region: StorageRegion) -> String {
    switch region.view.selection {
    case .unknown: " (unknown view)"
    case .wholeElements: " (elements)"
    case let .component(name): " (component \(name))"
    case .custom: " (custom view)"
    }
}

private func isSimpleWrite(_ behavior: WriteBehavior) -> Bool {
    switch behavior {
    case .overwrite, .initialize: true
    case .accumulate, .custom: false
    }
}
