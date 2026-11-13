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

/// An operation identity in a normalized structured program. IDs follow source
/// traversal, not runtime execution counts; only one conditional arm executes.
public struct OperationID: Hashable, Sendable {
    public let rawValue: Int

    public init(_ rawValue: Int) {
        self.rawValue = rawValue
    }
}

/// Logical contents of stable storage. A new version allocates no physical buffer.
public struct StorageVersion: Hashable, Sendable {
    public let storage: StorageID
    public let generation: Int

    public init(_ storage: StorageID, generation: Int) {
        self.storage = storage
        self.generation = generation
    }
}

public enum DependencyKind: String, Hashable, Sendable {
    /// Entry into an enclosing conditional, rather than completion of that
    /// conditional. Ordinary order/value edges refer to operation completion.
    case entry
    case order
    case value
    case read
    case write
    case anti
}

public struct Dependency: Hashable, Sendable {
    public let operation: OperationID
    public let kind: DependencyKind
}

/// The source grammar is reused for expression spelling, with exclusively SSA
/// references. Handle definitions stay at construction sites; terminals refer
/// to those definitions rather than constructing captured closures a second time.
public struct NormalizedProgram: Sendable {
    public let name: String
    public let parameters: [Parameter]
    public let storage: [StorageResource]
    public let disjointStorage: [DisjointStorage]
    public let body: NormalizedRegion
    public let finalStorage: [StorageVersion]
}

public struct NormalizedRegion: Sendable {
    public let operations: [NormalizedOperation]
}

public struct NormalizedOperation: Sendable {
    public let id: OperationID
    public let dependencies: [Dependency]
    public let kind: NormalizedOperationKind
}

public indirect enum NormalizedOperationKind: Sendable {
    case binding(BindingInitializer)
    case check(SwiftFragment, reads: [VersionedRead])
    case drain(source: PullExpression, destination: PushExpression, execution: Execution, effects: TerminalEffects)
    case collective(Collective, effects: TerminalEffects)
    case conditional(
        condition: ValueExpression,
        then: NormalizedRegion,
        else: NormalizedRegion,
        bindings: [BindingJoin],
        storage: [StorageJoin]
    )
}

/// A structured region result, not a buffer copy or an eagerly evaluated select.
/// The result receives the selected arm's SSA binding. Inputs can be entry values.
public struct BindingJoin: Sendable {
    public let result: Parameter
    public let thenValue: SymbolID
    public let elseValue: SymbolID
}

public struct StorageJoin: Sendable {
    public let result: StorageVersion
    public let thenValue: StorageVersion
    public let elseValue: StorageVersion
}

public enum ReadReason: String, Sendable {
    case endpoint
    case accumulation
    case preservation
    case workspace
    case check
}

/// Selection contracts/routing are retained, even though this first pass versions
/// whole logical resources. Partial writes depend on the preceding whole version.
/// For preservation/workspace reasons, region/routing identifies the write whose
/// untouched complement survives; it is not an assertion that only that region is read.
public struct VersionedRead: Sendable {
    public let version: StorageVersion
    public let region: StorageRegion
    public let routing: [RoutingContract]
    public let reason: ReadReason
}

public struct VersionedWrite: Sendable {
    public let previous: StorageVersion
    public let result: StorageVersion
    public let region: StorageRegion
    public let routing: [RoutingContract]
    public let behavior: WriteBehavior
    /// Whole-resource overwrite/initialization with established full coverage.
    /// A kill removes a value dependency, never a required ordering dependency.
    public let killsPrevious: Bool
    /// Some possible selected handles do not write this resource. Repeated
    /// records with the same result describe alternative views, not extra writes.
    public let conditional: Bool
}

public struct TerminalEffects: Sendable {
    public let reads: [VersionedRead]
    public let writes: [VersionedWrite]
}

public enum NormalizationError: Error, Equatable {
    case unsupportedNetworkParameter(SymbolID)
    case unsupportedMutableCapture(SymbolID)
    case unknownDisjointness(StorageID, StorageID)
    case unsupportedOverlap(StorageID)
    case missingAccessSafety
    case customWrite(StorageID)
    case multipleWrites(StorageID)
    case tooManyHandleAlternatives
}
