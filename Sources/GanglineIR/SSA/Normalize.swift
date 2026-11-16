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

public extension Program {
    /// Checks the program and returns a representation with a distinct identity
    /// for each binding definition and each version of a storage resource.
    ///
    /// The pass preserves statement order and uses the supplied access contracts
    /// to model reads and writes. The caller must establish those contracts before
    /// executing emitted code.
    ///
    /// - Throws: A StructureError for an invalid declaration or reference, or a
    ///   NormalizationError for storage effects the pass cannot represent.
    func normalized() throws -> NormalizedProgram {
        try validateStructure()
        return try Normalizer().run(self)
    }
}

struct Environment {
    var bindings: [SymbolID: SymbolID] = [:]
    var storage: [StorageID: StorageVersion] = [:]
    var last: OperationID?
    var atRegionEntry = false
    var readers: [StorageID: Set<OperationID>] = [:]
}

struct Access {
    let region: StorageRegion
    let routes: [RoutingContract]
    /// A reduction changes the iteration domain, so its inner read cannot be
    /// justified as the same-index read paired with a terminal's destination.
    let reduced: Bool
}

struct PendingWrite {
    let access: Access
    let behavior: WriteBehavior
    let workspace: Bool
}

struct Footprint {
    var reads: [Access] = []
    var writes: [PendingWrite] = []
}

final class Normalizer {
    var mutableSymbols: Set<SymbolID> = []
    var captureError: NormalizationError?
    var nextSymbol = 0
    var nextOperation = 0
    var generations: [StorageID: Int] = [:]
    var definitions: [SymbolID: OperationID] = [:]
    var storageDefinitions: [StorageVersion: OperationID] = [:]
    var bindingMetadata: [SymbolID: Parameter] = [:]
    var pulls: [SymbolID: [PullExpression]] = [:]
    var pushes: [SymbolID: [PushExpression]] = [:]
    var resources: [StorageResource] = []
    var disjoint: [DisjointStorage] = []
    // Aliasing must be excluded across terminals too: otherwise writing resource
    // A could silently invalidate the current version of distinct resource B.
    var observed: Set<StorageID> = []
    var modified: Set<StorageID> = []

    func fresh() -> SymbolID {
        defer { nextSymbol += 1 }
        return SymbolID(nextSymbol)
    }

    func operationID() -> OperationID {
        defer { nextOperation += 1 }
        return OperationID(nextOperation)
    }

    func version(_ storage: StorageID) -> StorageVersion {
        generations[storage, default: 0] += 1
        return StorageVersion(storage, generation: generations[storage]!)
    }

    func binding<E>(_ source: Binding<E>) -> Binding<E> {
        Binding(fresh(), source.name, type: source.type)
    }

    func reference<E>(_ source: Reference<E>, _ env: Environment) -> Reference<E> {
        Reference(env.bindings[source.symbol]!)
    }

    func parameter(_ source: Parameter, _ env: inout Environment) -> Parameter {
        let result: Parameter
        let old: SymbolID
        let new: SymbolID
        switch source {
        case let .value(b):
            let replacement = binding(b)
            result = .value(replacement)
            old = b.id.symbol
            new = replacement.id.symbol
        case let .pull(b):
            let replacement = binding(b)
            result = .pull(replacement)
            old = b.id.symbol
            new = replacement.id.symbol
        case let .push(b):
            let replacement = binding(b)
            result = .push(replacement)
            old = b.id.symbol
            new = replacement.id.symbol
        }
        env.bindings[old] = new
        bindingMetadata[new] = result
        return result
    }

    func run(_ program: Program) throws -> NormalizedProgram {
        var env = Environment()
        let inputs = program.parameters.map { parameter($0, &env) }
        resources = program.storage.map { resource in
            let provenance: StorageProvenance = switch resource.provenance {
            case .unknown: .unknown
            case let .borrowed(id): .borrowed(reference(id, env))
            case let .workspace(id): .workspace(reference(id, env))
            }
            env.storage[resource.id] = StorageVersion(resource.id, generation: 0)
            return StorageResource(resource.id, resource.name, provenance: provenance)
        }
        disjoint = program.disjointStorage
        let body = try region(program.body, &env)
        if let captureError {
            throw captureError
        }
        return NormalizedProgram(
            name: program.name,
            parameters: inputs,
            storage: resources,
            disjointStorage: disjoint,
            body: body,
            finalStorage: resources.map { env.storage[$0.id]! }
        )
    }

    func fragment(_ source: SwiftFragment, _ env: Environment) -> SwiftFragment {
        for ref in source.references where mutableSymbols.contains(ref.binding.symbol) {
            var parent = ref.occurrence.id == source.syntax.id ? nil : ref.occurrence.parent
            var explicitCapture = false
            while let node = parent {
                if node.is(ClosureCaptureSyntax.self) {
                    explicitCapture = true
                }
                if node.is(ClosureExprSyntax.self) {
                    if !explicitCapture {
                        captureError = .unsupportedMutableCapture(ref.binding.symbol)
                    }
                    explicitCapture = false
                }
                if node.id == source.syntax.id {
                    break
                }
                parent = node.parent
            }
        }
        // Keep syntax and exact occurrences intact; only their lexical binding
        // identities change. A later emitter chooses hygienic names and rewrites
        // these occurrences, never performing a spelling-based substitution.
        return SwiftFragment(source.syntax, references: source.references.map {
            SwiftReference($0.occurrence, binding: reference($0.binding, env))
        })
    }

    func value(_ source: ValueExpression, _ env: Environment) -> ValueExpression {
        switch source {
        case let .reference(id): .reference(reference(id, env))
        case let .swift(code): .swift(fragment(code, env))
        }
    }

    func view(_ source: StorageRegion, _ env: Environment) -> StorageRegion {
        let selection: ViewSelection = switch source.view.selection {
        case let .custom(code): .custom(fragment(code, env))
        default: source.view.selection
        }
        return StorageRegion(
            source.storage,
            mapping: source.mapping.map { fragment($0, env) },
            view: ViewContract(
                key: source.view.key,
                selection: selection,
                coverage: source.view.coverage,
                physicalAccess: source.view.physicalAccess,
                retarget: source.view.retarget.map { fragment($0, env) }
            )
        )
    }

    func pull(_ source: PullExpression, _ env: Environment) -> PullExpression {
        switch source {
        case let .reference(id):
            .reference(reference(id, env))
        case let .endpoint(e):
            .endpoint(PullEndpoint(
                fragment(e.construction, env),
                shape: e.shape.map { fragment($0, env) },
                reads: e.reads.map { view($0, env) }
            ))
        case let .map(p, f):
            .map(source: pull(p, env), transform: fragment(f, env))
        case let .zip(ps):
            .zip(ps.map { pull($0, env) })
        case let .gather(p, shape, index, routing):
            .gather(source: pull(p, env), shape: fragment(shape, env), index: fragment(index, env), routing: routing)
        case let .segmentedReduce(p, offsets, initial, combining, semantics):
            .segmentedReduce(
                source: pull(p, env),
                offsets: fragment(offsets, env),
                initial: fragment(initial, env),
                combining: fragment(combining, env),
                semantics: semantics
            )
        }
    }

    func push(_ source: PushExpression, _ env: Environment) -> PushExpression {
        switch source {
        case let .reference(id):
            .reference(reference(id, env))
        case let .endpoint(e):
            .endpoint(PushEndpoint(
                fragment(e.construction, env),
                shape: e.shape.map { fragment($0, env) },
                reads: e.reads.map { view($0, env) },
                writes: e.writes.map { write in
                    let behavior: WriteBehavior = switch write.behavior {
                    case let .custom(code): .custom(fragment(code, env))
                    default: write.behavior
                    }
                    return StorageWrite(view(write.region, env), behavior)
                }
            ))
        case let .contramap(p, auxiliary, f):
            .contramap(
                destination: push(p, env),
                auxiliary: auxiliary.map { pull($0, env) },
                transform: fragment(f, env)
            )
        case let .contrazip(ps):
            .contrazip(ps.map { push($0, env) })
        case let .scatter(p, shape, index, routing):
            .scatter(
                destination: push(p, env),
                shape: fragment(shape, env),
                index: fragment(index, env),
                routing: routing
            )
        }
    }

    func execution(_ source: Execution, _ env: Environment) -> Execution {
        Execution(
            backend: fragment(source.backend, env),
            context: source.context.map { fragment($0, env) },
            awaits: source.awaits,
            tryKind: source.tryKind,
            accessSafety: source.accessSafety,
            overlapSafety: source.overlapSafety
        )
    }

    func reduction(_ r: Reduction, _ env: Environment) -> Reduction {
        Reduction(
            source: pull(r.source, env),
            initial: fragment(r.initial, env),
            combining: fragment(r.combining, env),
            output: push(r.output, env),
            scratch: Workspace(fragment(r.scratch.value, env), regions: r.scratch.regions.map { view($0, env) }),
            execution: execution(r.execution, env),
            semantics: r.semantics
        )
    }

    func initializer(_ source: BindingInitializer, _ env: inout Environment) -> BindingInitializer {
        let result: BindingInitializer
        let old: SymbolID
        let new: SymbolID
        switch source {
        case let .value(b, v):
            let expression = value(v, env)
            let replacement = binding(b)
            result = .value(replacement, expression)
            old = b.id.symbol
            new = replacement.id.symbol
            bindingMetadata[new] = .value(replacement)
        case let .pull(b, p):
            let expression = pull(p, env)
            let replacement = binding(b)
            result = .pull(replacement, expression)
            old = b.id.symbol
            new = replacement.id.symbol
            bindingMetadata[new] = .pull(replacement)
            pulls[new] = [expression]
        case let .push(b, p):
            let expression = push(p, env)
            let replacement = binding(b)
            result = .push(replacement, expression)
            old = b.id.symbol
            new = replacement.id.symbol
            bindingMetadata[new] = .push(replacement)
            pushes[new] = [expression]
        }
        env.bindings[old] = new
        return result
    }

    func assignment(_ source: Assignment, _ env: inout Environment) -> BindingInitializer {
        // Reuse declaration metadata; the old lexical identity continues to map
        // to a freshly defined immutable binding after evaluating the RHS.
        switch source {
        case let .value(id, v):
            guard case let .value(b) = bindingMetadata[env.bindings[id.symbol]!]! else { preconditionFailure() }
            return initializer(.value(ValueBinding(id, b.name, type: b.type), v), &env)
        case let .pull(id, p):
            guard case let .pull(b) = bindingMetadata[env.bindings[id.symbol]!]! else { preconditionFailure() }
            return initializer(.pull(PullBinding(id, b.name, type: b.type), p), &env)
        case let .push(id, p):
            guard case let .push(b) = bindingMetadata[env.bindings[id.symbol]!]! else { preconditionFailure() }
            return initializer(.push(PushBinding(id, b.name, type: b.type), p), &env)
        }
    }

    func symbol(_ b: BindingInitializer) -> SymbolID {
        switch b {
        case let .value(b, _): b.id.symbol
        case let .pull(b, _): b.id.symbol
        case let .push(b, _): b.id.symbol
        }
    }

    func terminal(_ value: Terminal, _ env: inout Environment, _ output: inout [NormalizedOperation]) throws {
        switch value {
        case let .drain(p, q, e):
            let p = pull(p, env)
            let q = push(q, env)
            let e = execution(e, env)
            let footprints = try combine(accesses(p, [], false), accesses(q, []))
            var deps = ordered(env)
            dependencies(p, &deps)
            dependencies(q, &deps)
            dependencies(e, &deps)
            let id = operationID()
            let effects = try effects(footprints, e, id, &env, &deps)
            append(id, .terminal(.drain(source: p, destination: q, execution: e), effects: effects), deps, &env, &output)
        case let .reduceTree(source):
            try terminalReduction(source, chunks: nil, &env, &output)
        case let .reduceChunks(source, chunks):
            try terminalReduction(source, chunks: chunks, &env, &output)
        }
    }

    func terminalReduction(
        _ source: Reduction,
        chunks: SwiftFragment?,
        _ env: inout Environment,
        _ output: inout [NormalizedOperation]
    ) throws {
        let r = reduction(source, env)
        var deps = ordered(env)
        let replacement: Terminal
        if let chunks {
            let chunks = fragment(chunks, env)
            dependencies(chunks, &deps)
            replacement = .reduceChunks(r, chunkCount: chunks)
        } else {
            replacement = .reduceTree(r)
        }
        var footprints = try combine(accesses(r.source, [], true), accesses(r.output, []))
        for i in footprints.indices {
            for region in r.scratch.regions {
                footprints[i].writes.append(PendingWrite(
                    access: Access(region: region, routes: [], reduced: false),
                    behavior: .overwrite,
                    workspace: true
                ))
            }
        }
        dependencies(r.source, &deps)
        dependencies(r.output, &deps)
        dependencies(r.initial, &deps)
        dependencies(r.combining, &deps)
        dependencies(r.scratch.value, &deps)
        dependencies(r.execution, &deps)
        for region in r.scratch.regions {
            dependencies(region, &deps)
        }
        let id = operationID()
        let effects = try effects(footprints, r.execution, id, &env, &deps)
        append(id, .terminal(replacement, effects: effects), deps, &env, &output)
    }

    func region(_ source: Statement, _ env: inout Environment) throws -> NormalizedRegion {
        var operations: [NormalizedOperation] = []
        try statement(source, &env, &operations)
        return NormalizedRegion(operations: operations)
    }

    func statement(_ source: Statement, _ env: inout Environment, _ output: inout [NormalizedOperation]) throws {
        switch source {
        case let .sequence(statements):
            for child in statements {
                try statement(child, &env, &output)
            }
        case let .letBinding(b, body), let .varBinding(b, body):
            let scope = Set(env.bindings.keys)
            let replacement = initializer(b, &env)
            if case .varBinding = source {
                mutableSymbols.insert(symbol(b))
            }
            emitBinding(replacement, &env, &output)
            try statement(body, &env, &output)
            env.bindings = env.bindings.filter { scope.contains($0.key) }
        case let .assign(a):
            let replacement = assignment(a, &env)
            emitBinding(replacement, &env, &output)
        case let .check(code, regions):
            let code = fragment(code, env)
            let reads = regions.map { view($0, env) }
            try aliasCheck(reads: reads.map(\.storage), writes: [])
            let id = operationID()
            var deps = ordered(env)
            dependencies(code, &deps)
            let versions = reads.map { r in
                let v = env.storage[r.storage]!
                readDependency(v, &deps)
                env.readers[r.storage, default: []].insert(id)
                return VersionedRead(version: v, region: r, routing: [], reason: .check)
            }
            append(id, .check(code, reads: versions), deps, &env, &output)
        case let .terminal(value):
            try terminal(value, &env, &output)
        case let .conditional(condition, yes, no):
            let condition = value(condition, env)
            let id = operationID()
            var deps = ordered(env)
            dependencies(condition, &deps)
            // This ID denotes condition evaluation and the structured region's
            // completion. Arm operations depend on entry through an entry edge;
            // results below are available only at region exit (no speculation).
            var thenEnv = env
            thenEnv.last = id
            thenEnv.atRegionEntry = true
            var elseEnv = thenEnv
            let thenRegion = try region(yes, &thenEnv)
            let elseRegion = try region(no, &elseEnv)
            var bindingJoins: [BindingJoin] = []
            for key in env.bindings.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                let a = thenEnv.bindings[key]!
                let b = elseEnv.bindings[key]!
                guard a != b else { continue }
                var temporary = Environment()
                let result = parameter(bindingMetadata[a]!, &temporary)
                let resultID = temporary.bindings[a]!
                env.bindings[key] = resultID
                definitions[resultID] = id
                if let p = pulls[a], let q = pulls[b] {
                    pulls[resultID] = p + q
                }
                if let p = pushes[a], let q = pushes[b] {
                    pushes[resultID] = p + q
                }
                bindingJoins.append(BindingJoin(result: result, thenValue: a, elseValue: b))
            }
            var storageJoins: [StorageJoin] = []
            for resource in resources {
                let a = thenEnv.storage[resource.id]!
                let b = elseEnv.storage[resource.id]!
                if a != b {
                    let v = version(resource.id)
                    env.storage[resource.id] = v
                    storageDefinitions[v] = id
                    storageJoins.append(StorageJoin(result: v, thenValue: a, elseValue: b))
                }
                env.readers[resource.id] = thenEnv.readers[resource.id, default: []].union(elseEnv.readers[
                    resource.id,
                    default: []
                ])
            }
            // No arm-to-parent graph edge: arm completion is structural, avoiding
            // a cycle between entry ordering and the enclosing region result.
            append(
                id,
                .conditional(
                    condition: condition,
                    then: thenRegion,
                    else: elseRegion,
                    bindings: bindingJoins,
                    storage: storageJoins
                ),
                deps,
                &env,
                &output
            )
        }
    }

    func emitBinding(_ b: BindingInitializer, _ env: inout Environment, _ output: inout [NormalizedOperation]) {
        let id = operationID()
        var deps = ordered(env)
        switch b {
        case let .value(_, v): dependencies(v, &deps)
        case let .pull(_, p): dependencies(p, &deps)
        case let .push(_, p): dependencies(p, &deps)
        }
        definitions[symbol(b)] = id
        append(id, .binding(b), deps, &env, &output)
    }

    func append(
        _ id: OperationID,
        _ kind: NormalizedOperationKind,
        _ dependencies: Set<Dependency>,
        _ env: inout Environment,
        _ output: inout [NormalizedOperation]
    ) {
        let sorted = dependencies.sorted {
            if $0.operation.rawValue != $1.operation.rawValue {
                return $0.operation.rawValue < $1.operation.rawValue
            }
            return $0.kind.rawValue < $1.kind.rawValue
        }
        output.append(NormalizedOperation(id: id, dependencies: sorted, kind: kind))
        env.last = id
        env.atRegionEntry = false
    }

    func ordered(_ env: Environment) -> Set<Dependency> {
        env.last.map { [Dependency(operation: $0, kind: env.atRegionEntry ? .entry : .order)] } ?? []
    }

    func dependency(_ symbol: SymbolID, _ deps: inout Set<Dependency>) {
        if let operation = definitions[symbol] {
            deps.insert(Dependency(operation: operation, kind: .value))
        }
    }

    func readDependency(_ v: StorageVersion, _ deps: inout Set<Dependency>) {
        if let operation = storageDefinitions[v] {
            deps.insert(Dependency(operation: operation, kind: .read))
        }
    }

    func dependencies(_ code: SwiftFragment, _ deps: inout Set<Dependency>) {
        for ref in code.references {
            dependency(ref.binding.symbol, &deps)
        }
    }

    func dependencies(_ v: ValueExpression, _ deps: inout Set<Dependency>) {
        switch v {
        case let .reference(id): dependency(id.symbol, &deps)
        case let .swift(code): dependencies(code, &deps)
        }
    }

    func dependencies(_ region: StorageRegion, _ deps: inout Set<Dependency>) {
        if let code = region.mapping {
            dependencies(code, &deps)
        }
        if let code = region.view.retarget {
            dependencies(code, &deps)
        }
        if case let .custom(code) = region.view.selection {
            dependencies(code, &deps)
        }
    }

    func dependencies(_ e: Execution, _ deps: inout Set<Dependency>) {
        dependencies(e.backend, &deps)
        if let code = e.context {
            dependencies(code, &deps)
        }
    }

    func dependencies(_ p: PullExpression, _ deps: inout Set<Dependency>) {
        switch p {
        case let .reference(id):
            dependency(id.symbol, &deps)
        case let .endpoint(e):
            dependencies(e.construction, &deps)
            if let code = e.shape {
                dependencies(code, &deps)
            }
            for r in e.reads {
                dependencies(r, &deps)
            }
        case let .map(p, f):
            dependencies(p, &deps)
            dependencies(f, &deps)
        case let .zip(ps):
            for p in ps {
                dependencies(p, &deps)
            }
        case let .gather(p, shape, index, _):
            dependencies(p, &deps)
            dependencies(shape, &deps)
            dependencies(index, &deps)
        case let .segmentedReduce(p, offsets, initial, combining, _):
            dependencies(p, &deps)
            dependencies(offsets, &deps)
            dependencies(initial, &deps)
            dependencies(combining, &deps)
        }
    }

    func dependencies(_ p: PushExpression, _ deps: inout Set<Dependency>) {
        switch p {
        case let .reference(id):
            dependency(id.symbol, &deps)
        case let .endpoint(e):
            dependencies(e.construction, &deps)
            if let code = e.shape {
                dependencies(code, &deps)
            }
            for r in e.reads {
                dependencies(r, &deps)
            }
            for w in e.writes {
                dependencies(w.region, &deps)
                if case let .custom(code) = w.behavior {
                    dependencies(code, &deps)
                }
            }
        case let .contramap(p, auxiliary, f):
            dependencies(p, &deps)
            for a in auxiliary {
                dependencies(a, &deps)
            }
            dependencies(f, &deps)
        case let .contrazip(ps):
            for p in ps {
                dependencies(p, &deps)
            }
        case let .scatter(p, shape, index, _):
            dependencies(p, &deps)
            dependencies(shape, &deps)
            dependencies(index, &deps)
        }
    }
}
