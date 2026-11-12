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

/// Source type spelling, not an inferred or resolved Swift type.
public struct SwiftType: Sendable {
    public let syntax: TypeSyntax

    public init(_ syntax: TypeSyntax) {
        self.syntax = syntax
    }
}

/// One exact free value reference inside a Swift fragment. Network references
/// cannot be supplied here; network composition belongs in the network grammar.
/// Exact occurrences distinguish captures from same-named closure parameters.
public struct SwiftReference: Sendable {
    public let occurrence: DeclReferenceExprSyntax
    public let binding: ValueID

    public init(_ occurrence: DeclReferenceExprSyntax, binding: ValueID) {
        self.occurrence = occurrence
        self.binding = binding
    }
}

/// Opaque Swift code with explicit references to surrounding IR bindings.
///
/// The frontend must report every free value reference to an IR binding,
/// including active captures, and reject hidden network captures/composition.
/// Globals and local Swift bindings stay in Swift syntax.
/// The core validates supplied references but does not discover missing ones,
/// resolve Swift names, prove purity, or supply a scalar derivative provider.
public struct SwiftFragment: Sendable {
    public let syntax: ExprSyntax
    public let references: [SwiftReference]

    public init(_ syntax: ExprSyntax, references: [SwiftReference] = []) {
        self.syntax = syntax
        self.references = references
    }
}
