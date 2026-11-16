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

public enum StructureError: Error, Equatable {
    case duplicateSymbol(SymbolID)
    case unboundSymbol(SymbolID)
    case assignmentToImmutableBinding(SymbolID)
    case duplicateStorage(StorageID)
    case unknownStorage(StorageID)
    case invalidProductArity
    case selfDisjointStorage(StorageID)
    case referenceOutsideFragment(SymbolID)
    case duplicateFragmentReference
    case memberNameReference(SymbolID)
}

public extension Program {
    /// Checks lexical identity, assignment mutability, typed reference scope, resource
    /// declarations and supplied Swift reference occurrences. It does not discover missing free
    /// references, validate Swift types, or establish effects, bounds or aliases.
    func validateStructure() throws {
        var checker = StructureChecker()
        for resource in storage {
            guard checker.storage.insert(resource.id).inserted else {
                throw StructureError.duplicateStorage(resource.id)
            }
        }
        for parameter in parameters {
            switch parameter {
            case let .value(binding): try checker.bind(binding, mutable: false)
            case let .pull(binding): try checker.bind(binding, mutable: false)
            case let .push(binding): try checker.bind(binding, mutable: false)
            }
        }
        for resource in storage {
            switch resource.provenance {
            case .unknown: break
            case let .borrowed(id), let .workspace(id): try checker.reference(id)
            }
        }
        for relation in disjointStorage {
            guard checker.storage.contains(relation.first) else { throw StructureError.unknownStorage(relation.first) }
            guard checker.storage.contains(relation.second) else { throw StructureError.unknownStorage(relation.second) }
            guard relation.first != relation.second else { throw StructureError.selfDisjointStorage(relation.first) }
        }
        try checker.statement(body)
    }
}

private final class ReferenceOccurrences: SyntaxVisitor {
    var ids: Set<SyntaxIdentifier> = []

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        ids.insert(node.id)
        return .visitChildren
    }
}

private struct StructureChecker {
    // AnyHashable retains Reference<E>'s category in this shared scope table.
    // Raw SymbolIDs are tracked separately to reject cross-category duplicates.
    var bindings: [AnyHashable: Bool] = [:]
    var declared: Set<SymbolID> = []
    var storage: Set<StorageID> = []

    mutating func bind(_ binding: Binding<some Any>, mutable: Bool) throws {
        guard declared.insert(binding.id.symbol).inserted else { throw StructureError.duplicateSymbol(binding.id.symbol) }
        bindings[AnyHashable(binding.id)] = mutable
    }

    func reference(_ id: Reference<some Any>) throws {
        guard bindings[AnyHashable(id)] != nil else { throw StructureError.unboundSymbol(id.symbol) }
    }

    func fragment(_ fragment: SwiftFragment) throws {
        let occurrences = ReferenceOccurrences(viewMode: .sourceAccurate)
        occurrences.walk(fragment.syntax)
        var seen: Set<SyntaxIdentifier> = []
        for capture in fragment.references {
            try reference(capture.binding)
            guard occurrences.ids.contains(capture.occurrence.id) else {
                throw StructureError.referenceOutsideFragment(capture.binding.symbol)
            }
            if let parent = capture.occurrence.parent?.as(MemberAccessExprSyntax.self),
               parent.declName.id == capture.occurrence.id
            {
                throw StructureError.memberNameReference(capture.binding.symbol)
            }
            guard seen.insert(capture.occurrence.id).inserted else { throw StructureError.duplicateFragmentReference }
        }
    }

    func region(_ region: StorageRegion) throws {
        guard storage.contains(region.storage) else { throw StructureError.unknownStorage(region.storage) }
        if case let .custom(selection) = region.view.selection {
            try fragment(selection)
        }
        if let retarget = region.view.retarget {
            try fragment(retarget)
        }
        if let mapping = region.mapping {
            try fragment(mapping)
        }
    }

    func write(_ write: StorageWrite) throws {
        try region(write.region)
        if case let .custom(contract) = write.behavior {
            try fragment(contract)
        }
    }

    func expression(_ expression: ValueExpression) throws {
        switch expression {
        case let .reference(id): try reference(id)
        case let .swift(code): try fragment(code)
        }
    }

    func expression(_ expression: PullExpression) throws {
        switch expression {
        case let .reference(id): try reference(id)
        case let .endpoint(endpoint):
            try fragment(endpoint.construction)
            if let shape = endpoint.shape {
                try fragment(shape)
            }
            for read in endpoint.reads {
                try region(read)
            }
        case let .map(source, transform):
            try self.expression(source)
            try fragment(transform)
        case let .zip(operands):
            guard operands.count >= 2 else { throw StructureError.invalidProductArity }
            for operand in operands {
                try self.expression(operand)
            }
        case let .gather(source, shape, index, _):
            try self.expression(source)
            try fragment(shape)
            try fragment(index)
        case let .segmentedReduce(source, offsets, initial, combining, _):
            try self.expression(source)
            try fragment(offsets)
            try fragment(initial)
            try fragment(combining)
        }
    }

    func expression(_ expression: PushExpression) throws {
        switch expression {
        case let .reference(id): try reference(id)
        case let .endpoint(endpoint):
            try fragment(endpoint.construction)
            if let shape = endpoint.shape {
                try fragment(shape)
            }
            for read in endpoint.reads {
                try region(read)
            }
            for target in endpoint.writes {
                try write(target)
            }
        case let .contramap(destination, auxiliary, transform):
            try self.expression(destination)
            for source in auxiliary {
                try self.expression(source)
            }
            try fragment(transform)
        case let .contrazip(operands):
            guard operands.count >= 2 else { throw StructureError.invalidProductArity }
            for operand in operands {
                try self.expression(operand)
            }
        case let .scatter(destination, shape, index, _):
            try self.expression(destination)
            try fragment(shape)
            try fragment(index)
        }
    }

    func execution(_ execution: Execution) throws {
        try fragment(execution.backend)
        if let context = execution.context {
            try fragment(context)
        }
    }

    func reduction(_ reduction: Reduction) throws {
        try expression(reduction.source)
        try fragment(reduction.initial)
        try fragment(reduction.combining)
        try expression(reduction.output)
        try fragment(reduction.scratch.value)
        for resource in reduction.scratch.regions {
            try region(resource)
        }
        try execution(reduction.execution)
    }

    mutating func initialize(_ initializer: BindingInitializer, mutable: Bool) throws {
        switch initializer {
        case let .value(binding, value):
            try expression(value)
            try bind(binding, mutable: mutable)
        case let .pull(binding, value):
            try expression(value)
            try bind(binding, mutable: mutable)
        case let .push(binding, value):
            try expression(value)
            try bind(binding, mutable: mutable)
        }
    }

    func assign<E>(_ id: Reference<E>, value: E, check: (E) throws -> Void) throws {
        try reference(id)
        guard bindings[AnyHashable(id)] == true else { throw StructureError.assignmentToImmutableBinding(id.symbol) }
        try check(value)
    }

    mutating func statement(_ statement: Statement) throws {
        switch statement {
        case let .letBinding(initializer, body), let .varBinding(initializer, body):
            let outer = bindings
            defer { bindings = outer }
            let mutable = if case .varBinding = statement {
                true
            } else {
                false
            }
            try initialize(initializer, mutable: mutable)
            try self.statement(body)
        case let .assign(assignment):
            switch assignment {
            case let .value(id, value): try assign(id, value: value, check: expression)
            case let .pull(id, value): try assign(id, value: value, check: expression)
            case let .push(id, value): try assign(id, value: value, check: expression)
            }
        case let .sequence(statements):
            for child in statements {
                try self.statement(child)
            }
        case let .conditional(condition, thenBranch, elseBranch):
            try expression(condition)
            let entry = bindings
            defer { bindings = entry }
            // Both regions start in the same lexical environment. Global ID
            // uniqueness still spans both branches, including exclusive ones.
            try self.statement(thenBranch)
            bindings = entry
            try self.statement(elseBranch)
        case let .check(code, reads):
            try fragment(code)
            for read in reads {
                try region(read)
            }
        case let .terminal(value):
            try terminal(value)
        }
    }

    mutating func terminal(_ value: Terminal) throws {
        switch value {
        case let .drain(source, destination, execution):
            try expression(source)
            try expression(destination)
            try self.execution(execution)
        case let .reduceTree(reduction): try self.reduction(reduction)
        case let .reduceChunks(reduction, chunkCount):
            try self.reduction(reduction)
            try fragment(chunkCount)
        }
    }
}
