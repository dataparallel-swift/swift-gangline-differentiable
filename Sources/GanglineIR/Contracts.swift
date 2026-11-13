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

/// A supplied contract, not a proof performed by structural validation. The
/// description identifies the factory, caller obligation or entry check.
public enum Evidence: Sendable {
    case unknown
    case supplied(String)
}

/// Names a kernel parameter supplying already-provisioned stable storage.
/// Workspace identifies scratch intent; it does not imply exclusive ownership.
public enum StorageProvenance: Sendable {
    case unknown
    case borrowed(ValueID)
    case workspace(ValueID)
}

/// A relationship between logical resources' accessible physical ranges. An
/// absent relationship means unknown; read-only aliasing need not be excluded.
public struct DisjointStorage: Sendable {
    public let first: StorageID
    public let second: StorageID
    public let evidence: Evidence

    public init(_ first: StorageID, _ second: StorageID, evidence: Evidence) {
        self.first = first
        self.second = second
        self.evidence = evidence
    }
}

/// Selection is logical, independent of primal/cotangent physical layout.
public enum ViewSelection: Sendable {
    case unknown
    case wholeElements
    case component(String)
    case custom(SwiftFragment)
}

public enum Coverage: String, Sendable {
    case unknown
    /// A selected subset, with no guarantee of covering the whole domain.
    case partial
    case full
}

public enum PhysicalAccess: String, Sendable {
    case unknown
    /// Distinct logical element indices access disjoint physical slots.
    case disjointElements
    /// A logical component access can read/rewrite its enclosing element.
    case enclosingElement
}

/// Retarget names the view-provider operation for the corresponding cotangent
/// resource, not a byte-offset mapping. Unknown contracts prohibit optimistic
/// transformation; no dual view is synthesized by this AST.
public struct ViewContract: Sendable {
    /// Program-scoped identity of this logical view mapping/domain, within a
    /// resource. Equal keys assert equivalent indexing, not just equal Swift text.
    /// Absence does not establish that two endpoints select the same element.
    public let key: String?
    public let selection: ViewSelection
    /// Coverage of the backing logical resource by the view's entire domain,
    /// before gather/scatter restricts which indices a terminal visits.
    public let coverage: Coverage
    public let physicalAccess: PhysicalAccess
    public let retarget: SwiftFragment?

    public init(
        key: String? = nil,
        selection: ViewSelection = .unknown,
        coverage: Coverage = .unknown,
        physicalAccess: PhysicalAccess = .unknown,
        retarget: SwiftFragment? = nil
    ) {
        self.key = key
        self.selection = selection
        self.coverage = coverage
        self.physicalAccess = physicalAccess
        self.retarget = retarget
    }
}

/// Facts concern this route over its supplied iteration domain. Coverage is of
/// the underlying view, not automatically of the whole backing resource. Bounds
/// and injectivity do not imply coverage. A key explicitly relates routes; equal
/// Swift source text alone is not route identity.
public struct RoutingContract: Sendable {
    /// Program-scoped supplied identity for the mapping and iteration domain.
    /// Reusing a key asserts equivalence; it is not inferred from syntax spelling.
    public let key: String?
    public let inBounds: Evidence
    public let injective: Evidence
    public let coverage: Coverage

    public init(
        key: String? = nil,
        inBounds: Evidence = .unknown,
        injective: Evidence = .unknown,
        coverage: Coverage = .unknown
    ) {
        self.key = key
        self.inBounds = inBounds
        self.injective = injective
        self.coverage = coverage
    }
}

public enum AccessSafety: Sendable {
    case unknown
    /// The caller supplies a serial backend for this terminal.
    case serial(Evidence)
    /// The declared accesses are independent over the execution domain.
    case independent(Evidence)
}

/// Declared algebra is separate from tree/chunk execution order. No algebra
/// is inferred here from combining syntax; visible bodies can remain unknown.
/// Addition does not authorize reassociation, particularly for floating point.
public enum ReductionSemantics: Sendable {
    /// Algebra is not declared or established by analysis. The combining body
    /// may be available; later analysis can refine this to a known operation.
    case unknown
    case addition
}
