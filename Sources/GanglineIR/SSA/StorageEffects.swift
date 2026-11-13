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

extension Normalizer {
    func combine(_ a: [Footprint], _ b: [Footprint]) throws -> [Footprint] {
        guard a.count * b.count <= 256 else { throw NormalizationError.tooManyHandleAlternatives }
        return a.flatMap { x in
            b.map { y in
                Footprint(reads: x.reads + y.reads, writes: x.writes + y.writes)
            }
        }
    }

    func accesses(_ p: PullExpression, _ routes: [RoutingContract], _ reduced: Bool) throws -> [Footprint] {
        switch p {
        case let .reference(id):
            guard let alternatives = pulls[id.symbol] else {
                throw NormalizationError.unsupportedNetworkParameter(id.symbol)
            }
            let result = try alternatives.flatMap { try accesses($0, routes, reduced) }
            guard result.count <= 256 else { throw NormalizationError.tooManyHandleAlternatives }
            return result
        case let .endpoint(e):
            return [Footprint(reads: e.reads.map {
                Access(region: $0, routes: routes, reduced: reduced)
            })]
        case let .map(p, _):
            return try accesses(p, routes, reduced)
        case let .zip(ps):
            return try ps.reduce([Footprint()]) { try combine($0, accesses($1, routes, reduced)) }
        case let .gather(p, _, _, routing):
            return try accesses(p, routes + [routing], reduced)
        case let .segmentedReduce(p, _, _, _, _):
            return try accesses(p, routes, true)
        }
    }

    func accesses(_ p: PushExpression, _ routes: [RoutingContract]) throws -> [Footprint] {
        switch p {
        case let .reference(id):
            guard let alternatives = pushes[id.symbol] else {
                throw NormalizationError.unsupportedNetworkParameter(id.symbol)
            }
            let result = try alternatives.flatMap { try accesses($0, routes) }
            guard result.count <= 256 else { throw NormalizationError.tooManyHandleAlternatives }
            return result
        case let .endpoint(e):
            return [Footprint(
                reads: e.reads.map { Access(region: $0, routes: routes, reduced: false) },
                writes: e.writes.map {
                    PendingWrite(
                        access: Access(region: $0.region, routes: routes, reduced: false),
                        behavior: $0.behavior,
                        workspace: false
                    )
                }
            )]
        case let .contramap(p, auxiliary, _):
            return try auxiliary.reduce(accesses(p, routes)) { try combine($0, accesses($1, routes, false)) }
        case let .contrazip(ps):
            return try ps.reduce([Footprint()]) { try combine($0, accesses($1, routes)) }
        case let .scatter(p, _, _, routing):
            return try accesses(p, routes + [routing])
        }
    }

    func supplied(_ evidence: Evidence) -> Bool {
        if case .supplied = evidence {
            return true
        }
        return false
    }

    func aliasCheck(reads: [StorageID], writes: [StorageID]) throws {
        observed.formUnion(reads)
        observed.formUnion(writes)
        modified.formUnion(writes)

        for a in modified.sorted(by: { $0.rawValue < $1.rawValue }) {
            for b in observed.sorted(by: { $0.rawValue < $1.rawValue }) where a != b {
                guard disjoint.contains(where: {
                    (($0.first == a && $0.second == b) || ($0.first == b && $0.second == a)) && supplied($0.evidence)
                }) else {
                    throw NormalizationError.unknownDisjointness(a, b)
                }
            }
        }
    }

    func sameIndex(_ a: Access, _ b: Access) -> Bool {
        guard !a.reduced, !b.reduced,
              case .wholeElements = a.region.view.selection,
              case .wholeElements = b.region.view.selection,
              a.region.view.physicalAccess == .disjointElements,
              b.region.view.physicalAccess == .disjointElements,
              a.region.view.key != nil, a.region.view.key == b.region.view.key,
              a.routes.count == b.routes.count
        else {
            return false
        }

        return zip(a.routes, b.routes).allSatisfy {
            $0.key != nil && $0.key == $1.key && supplied($0.inBounds) && supplied($1.inBounds)
                && supplied($0.injective) && supplied($1.injective)
        }
    }

    func validateAccesses(_ f: Footprint, _ execution: Execution) throws {
        let independent: Bool
        let serial: Bool
        switch execution.accessSafety {
        case let .independent(e):
            independent = supplied(e)
            serial = false
        case let .serial(e):
            independent = false
            serial = supplied(e)
        case .unknown:
            independent = false
            serial = false
        }
        if !f.writes.isEmpty, !independent, !serial {
            throw NormalizationError.missingAccessSafety
        }
        var seen: Set<StorageID> = []
        for w in f.writes {
            let storage = w.access.region.storage
            guard seen.insert(storage).inserted else { throw NormalizationError.multipleWrites(storage) }
            if case .custom = w.behavior {
                throw NormalizationError.customWrite(storage)
            }
            let reads = f.reads.filter { $0.region.storage == storage }
            for r in reads where !independent && !sameIndex(r, w.access) {
                guard supplied(execution.overlapSafety) else { throw NormalizationError.unsupportedOverlap(storage) }
            }
        }
    }

    func kills(_ w: PendingWrite) -> Bool {
        let a = w.access
        switch w.behavior {
        case .initialize, .overwrite:
            if case .wholeElements = a.region.view.selection {
                return a.region.view.coverage == .full && a.routes
                    .allSatisfy { $0.coverage == .full && supplied($0.inBounds) }
            }
        default: break
        }
        return false
    }

    func effects(
        _ alternatives: [Footprint],
        _ execution: Execution,
        _ id: OperationID,
        _ env: inout Environment,
        _ deps: inout Set<Dependency>
    ) throws -> TerminalEffects {
        let allReads = alternatives.flatMap(\.reads)
        let allWrites = alternatives.flatMap(\.writes)
        try aliasCheck(reads: allReads.map { $0.region.storage }, writes: allWrites.map { $0.access.region.storage })
        for f in alternatives {
            try validateAccesses(f, execution)
        }
        var reads = allReads.map {
            VersionedRead(
                version: env.storage[$0.region.storage]!,
                region: $0.region,
                routing: $0.routes,
                reason: .endpoint
            )
        }
        var writes: [VersionedWrite] = []
        let targets = Set(allWrites.map { $0.access.region.storage }).sorted { $0.rawValue < $1.rawValue }
        for storage in targets {
            let previous = env.storage[storage]!
            let result = version(storage)
            // An alternative that discards or selects another buffer preserves
            // this buffer. Only unconditional full writes can kill its old value.
            let kill = execution.tryKind != .optional && alternatives.allSatisfy { f in
                f.writes.contains { $0.access.region.storage == storage && kills($0) }
            }
            let conditional = execution.tryKind == .optional || alternatives.contains { f in
                !f.writes.contains { $0.access.region.storage == storage }
            }
            for w in allWrites where w.access.region.storage == storage {
                let a = w.access
                if !kill {
                    let reason: ReadReason = if w.workspace {
                        .workspace
                    } else if case .accumulate = w.behavior {
                        .accumulation
                    } else {
                        .preservation
                    }
                    reads.append(VersionedRead(
                        version: previous,
                        region: a.region,
                        routing: a.routes,
                        reason: reason
                    ))
                }
                writes.append(VersionedWrite(
                    previous: previous,
                    result: result,
                    region: a.region,
                    routing: a.routes,
                    behavior: w.behavior,
                    killsPrevious: kill,
                    conditional: conditional
                ))
            }
            if let writer = storageDefinitions[previous] {
                deps.insert(Dependency(operation: writer, kind: .write))
            }
            for reader in env.readers[storage, default: []] {
                deps.insert(Dependency(operation: reader, kind: .anti))
            }
        }
        for r in reads {
            readDependency(r.version, &deps)
            env.readers[r.version.storage, default: []].insert(id)
        }
        for w in writes {
            env.storage[w.result.storage] = w.result
            storageDefinitions[w.result] = id
            env.readers[w.result.storage] = []
        }
        return TerminalEffects(reads: reads, writes: writes)
    }
}
