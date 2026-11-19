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

// MARK: Core IR

/// A description of a kernel that operates on already borrowed storage.
///
/// The caller keeps each storage resource alive and at a stable address until
/// execution finishes. A producer that reads mutable storage observes its
/// contents when a terminal runs, even if the producer was built earlier.
/// See validateStructure() to check declarations and normalized() to inspect
/// binding identities and storage versions.
public struct Program: Sendable {
    public let name: String
    public let parameters: [Parameter]
    public let storage: [StorageResource]
    public let disjointStorage: [DisjointStorage]
    public let body: Statement

    public init(
        name: String,
        parameters: [Parameter],
        storage: [StorageResource] = [],
        disjointStorage: [DisjointStorage] = [],
        body: Statement
    ) {
        self.name = name
        self.parameters = parameters
        self.storage = storage
        self.disjointStorage = disjointStorage
        self.body = body
    }
}

/// Bindings scope over their body. Sequence orders statements; it does not
/// extend a child binding's scope into its siblings. An empty sequence is valid.
public indirect enum Statement: Sendable {
    case letBinding(BindingInitializer, body: Statement)
    case varBinding(BindingInitializer, body: Statement)
    case assign(Assignment)
    case sequence([Statement])
    /// Evaluate the condition once on entry and execute only the selected branch.
    /// Branch-local bindings do not escape. Use an empty sequence for no else.
    /// Swift checks the condition's Bool type when numerical code is emitted.
    case conditional(condition: ValueExpression, then: Statement, else: Statement)
    /// Ordered, read-only validation. The fragment includes any try syntax and
    /// may fail, but must not mutate modeled storage or hide network execution.
    /// Declared regions and value captures must cover its reads. The check runs
    /// only if reached; preserve its region and position relative to effects.
    case check(SwiftFragment, reads: [StorageRegion])
    case terminal(Terminal)
}

/// Lazy indexed producers. Only producer-returning combinators are representable.
public indirect enum PullExpression: Sendable {
    case reference(PullID)
    case endpoint(PullEndpoint)
    case map(source: PullExpression, transform: SwiftFragment)
    case zip([PullExpression])
    case gather(
        source: PullExpression,
        shape: SwiftFragment,
        index: SwiftFragment,
        routing: RoutingContract = RoutingContract()
    )
    /// A lazy reduction of contiguous rank-one segments in the IR.
    /// Offsets are nonempty, nondecreasing in-bounds boundaries; they need not
    /// cover the whole source. There are offsets.count - 1 output elements.
    /// Empty segments produce initial. Combining must
    /// be associative with initial as identity; within-segment order is unspecified.
    /// Each requested segment reads source at production time and can be recomputed.
    /// No backend is invoked or workspace allocated by constructing this node.
    case segmentedReduce(
        source: PullExpression,
        offsets: SwiftFragment,
        initial: SwiftFragment,
        combining: SwiftFragment,
        semantics: ReductionSemantics = .unknown
    )
}

/// Lazy indexed consumers. Scalar code and routing remain Swift fragments.
public indirect enum PushExpression: Sendable {
    case reference(PushID)
    case endpoint(PushEndpoint)
    case contramap(destination: PushExpression, auxiliary: [PullExpression], transform: SwiftFragment)
    case contrazip([PushExpression])
    case scatter(
        destination: PushExpression,
        shape: SwiftFragment,
        index: SwiftFragment,
        routing: RoutingContract = RoutingContract()
    )
}

/// Scalar values remain Swift syntax. Network construction must use endpoints
/// with explicit contracts, rather than an opaque Swift-valued network escape.
public enum ValueExpression: Sendable {
    case reference(ValueID)
    case swift(SwiftFragment)
}

/// Heterogeneous parameters retain each binding's category.
public enum Parameter: Sendable {
    case value(ValueBinding)
    case pull(PullBinding)
    case push(PushBinding)
}

/// Each alternative pairs a binding with a matching initializer. Both let and
/// var share this sum, avoiding separate statement cases for each category.
public enum BindingInitializer: Sendable {
    case value(ValueBinding, ValueExpression)
    case pull(PullBinding, PullExpression)
    case push(PushBinding, PushExpression)
}

/// Assignment pairs a typed target and matching value. Binding metadata belongs
/// to its declaration; assignment does not repeat names or type annotations.
public enum Assignment: Sendable {
    case value(ValueID, ValueExpression)
    case pull(PullID, PullExpression)
    case push(PushID, PushExpression)
}

// MARK: Binding & identity

public typealias ValueID = Reference<ValueExpression>
public typealias PullID = Reference<PullExpression>
public typealias PushID = Reference<PushExpression>
public typealias ValueBinding = Binding<ValueExpression>
public typealias PullBinding = Binding<PullExpression>
public typealias PushBinding = Binding<PushExpression>

/// A category-specific lexical reference. Category does not describe Swift
/// payload types. Validation still checks scope and globally unique SymbolIDs.
public struct Reference<Expression>: Hashable, Sendable {
    public let symbol: SymbolID
    public var rawValue: Int {
        symbol.rawValue
    }

    public init(_ symbol: SymbolID) {
        self.symbol = symbol
    }

    public init(_ rawValue: Int) {
        symbol = SymbolID(rawValue)
    }
}

public struct Binding<Expression>: Sendable {
    public let id: Reference<Expression>
    public let name: String
    /// Absent when no annotation or compiler-assisted type information is available.
    public let type: SwiftType?

    public init(_ id: Reference<Expression>, _ name: String, type: SwiftType? = nil) {
        self.id = id
        self.name = name
        self.type = type
    }

    public init(_ id: SymbolID, _ name: String, type: SwiftType? = nil) {
        self.init(Reference(id), name, type: type)
    }
}

/// Lexical identity, independent of source names and Swift types.
public struct SymbolID: Hashable, Sendable {
    public let rawValue: Int
    public init(_ rawValue: Int) {
        self.rawValue = rawValue
    }
}

// MARK: Storage & endpoints

/// Lazy indexed producer construction, with declared storage dependencies.
/// Declared indexed reads occur when a terminal evaluates the producer. The
/// construction fragment itself retains its Swift behaviour; purity is not proved.
public struct PullEndpoint: Sendable {
    public let construction: SwiftFragment
    public let shape: SwiftFragment?
    public let reads: [StorageRegion]

    public init(_ construction: SwiftFragment, shape: SwiftFragment? = nil, reads: [StorageRegion]) {
        self.construction = construction
        self.shape = shape
        self.reads = reads
    }
}

/// Lazy indexed consumer construction. A discard sink can have no storage
/// effects. A custom sink can describe several resources, without owning them.
public struct PushEndpoint: Sendable {
    public let construction: SwiftFragment
    public let shape: SwiftFragment?
    public let reads: [StorageRegion]
    public let writes: [StorageWrite]

    public init(
        _ construction: SwiftFragment,
        shape: SwiftFragment? = nil,
        reads: [StorageRegion] = [],
        writes: [StorageWrite]
    ) {
        self.construction = construction
        self.shape = shape
        self.reads = reads
        self.writes = writes
    }
}

/// A logical resource, not a pointer, allocation or container type. Distinct IDs
/// are not by themselves evidence of disjoint physical storage.
public struct StorageID: Hashable, Sendable {
    public let rawValue: Int
    public init(_ rawValue: Int) {
        self.rawValue = rawValue
    }
}

public struct StorageResource: Sendable {
    public let provenance: StorageProvenance
    public let id: StorageID
    public let name: String

    public init(_ id: StorageID, _ name: String, provenance: StorageProvenance = .unknown) {
        self.provenance = provenance
        self.id = id
        self.name = name
    }
}

/// The view of a logical resource reached by an endpoint. An absent mapping is
/// unknown, not a proof of identity, full coverage or disjoint physical slots.
public struct StorageRegion: Sendable {
    public let storage: StorageID
    public let mapping: SwiftFragment?
    public let view: ViewContract

    public init(_ storage: StorageID, mapping: SwiftFragment? = nil, view: ViewContract = ViewContract()) {
        self.view = view
        self.storage = storage
        self.mapping = mapping
    }
}

public struct StorageWrite: Sendable {
    public let region: StorageRegion
    public let behavior: WriteBehavior

    public init(_ region: StorageRegion, _ behavior: WriteBehavior) {
        self.region = region
        self.behavior = behavior
    }
}

public enum WriteBehavior: Sendable {
    case initialize
    case overwrite
    /// Reads the old destination and adds the incoming contribution. This tag
    /// does not imply atomicity or authorize concurrent colliding writes.
    case accumulate
    /// Requires an explicit effect/derivative contract before transformation.
    case custom(SwiftFragment)
}

// MARK: Execution

/// Backend invocation syntax, not a scheduling policy chosen by the IR.
public struct Execution: Sendable {
    public let backend: SwiftFragment
    public let context: SwiftFragment?
    public let awaits: Bool
    public let tryKind: TryKind
    public let accessSafety: AccessSafety
    /// Supplied evidence that shared-resource reads/writes have no observable
    /// loop-carried logical dependence: iteration-local updates or enclosing-
    /// element reads solely preserving untouched components. This does not imply
    /// concurrent safety; the backend's accessSafety contract still applies.
    public let overlapSafety: Evidence

    public init(
        backend: SwiftFragment,
        context: SwiftFragment? = nil,
        awaits: Bool = false,
        tryKind: TryKind = .none,
        accessSafety: AccessSafety = .unknown,
        overlapSafety: Evidence = .unknown
    ) {
        self.backend = backend
        self.context = context
        self.awaits = awaits
        self.tryKind = tryKind
        self.accessSafety = accessSafety
        self.overlapSafety = overlapSafety
    }
}

public enum TryKind: String, Sendable {
    case none
    case propagate
    case optional
    case forced
}

// MARK: Terminals

/// Executing network operations connect lazy producers and consumers using a
/// supplied backend. Cases retain their algorithm, arguments and workspace;
/// reductions are not pointwise drains. Construction alone does not execute them.
public enum Terminal: Sendable {
    /// Uses Push.drain: construct the destination, then the source, then execution
    /// arguments. Capture must bind effectful operands explicitly if its original
    /// Swift call uses a different evaluation order.
    case drain(source: PullExpression, destination: PushExpression, execution: Execution)
    case reduceTree(Reduction)
    case reduceChunks(Reduction, chunkCount: SwiftFragment)
}

public struct Reduction: Sendable {
    public let semantics: ReductionSemantics
    public let source: PullExpression
    public let initial: SwiftFragment
    public let combining: SwiftFragment
    public let output: PushExpression
    public let scratch: Workspace
    public let execution: Execution

    public init(
        source: PullExpression,
        initial: SwiftFragment,
        combining: SwiftFragment,
        output: PushExpression,
        scratch: Workspace,
        execution: Execution,
        semantics: ReductionSemantics = .unknown
    ) {
        self.semantics = semantics
        self.source = source
        self.initial = initial
        self.combining = combining
        self.output = output
        self.scratch = scratch
        self.execution = execution
    }
}

/// Caller-provided collective workspace. These regions are clobbered by the
/// terminal; the selected collective defines its internal read/write schedule.
public struct Workspace: Sendable {
    public let value: SwiftFragment
    public let regions: [StorageRegion]

    public init(_ value: SwiftFragment, regions: [StorageRegion]) {
        self.value = value
        self.regions = regions
    }
}
