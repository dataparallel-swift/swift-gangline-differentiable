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

/// Experimental host-side capture only: rank-one Double, pure named scalar code.
/// No Gangline dependency and no numerical storage in these descriptors.
public struct UnaryFunction {
    let symbol: String
    public init(_ symbol: String, reference _: (Double) -> Double) {
        self.symbol = symbol
    }
}

public struct IndexFunction {
    let symbol: String
    public init(_ symbol: String, reference _: (Int) -> Double) {
        self.symbol = symbol
    }
}

public struct View {
    let network: Network
    let storage: Int
    let offset: Int
    public let count: Int
}

public struct Pull {
    let network: Network
    let id: Int
    public let count: Int

    public func map(_ function: UnaryFunction) -> Self {
        network.source(.map(id, function.symbol), count: count)
    }

    public func gather(_ indices: [Int]) -> Self {
        network.source(.gather(id, indices), count: indices.count)
    }
}

public struct Push {
    enum Policy { case overwrite, add, discard }
    let view: View
    let policy: Policy
    let route: [Int?]?

    public func drain(from source: Pull) {
        precondition(source.network === view.network, "mixed capture contexts")
        view.network.drains.append(Drain(source: source.id, sink: self))
    }
}

public func scatter(into destination: Push, indices: [Int?]) -> Push {
    precondition(destination.route == nil, "nested scatter outside this probe")
    return Push(view: destination.view, policy: destination.policy, route: indices)
}

struct Drain {
    let source: Int
    let sink: Push
}

enum Source {
    case read(View)
    case generate(Int, String)
    case map(Int, String)
    case gather(Int, [Int])
}

public final class Network {
    struct Buffer { let name: String; let count: Int }
    var buffers: [Buffer] = []
    var sources: [Source] = []
    var drains: [Drain] = []

    public init() {}

    public func external(_ name: String, count: Int) -> View {
        precondition(count >= 0 && !buffers.contains { $0.name == name })
        buffers.append(Buffer(name: name, count: count))
        return View(network: self, storage: buffers.count - 1, offset: 0, count: count)
    }

    public func view(_ parent: View, offset: Int, count: Int) -> View {
        precondition(parent.network === self)
        precondition(offset >= 0 && count >= 0 && offset + count <= parent.count)
        return View(network: self, storage: parent.storage, offset: parent.offset + offset, count: count)
    }

    func source(_ source: Source, count: Int) -> Pull {
        sources.append(source)
        return Pull(network: self, id: sources.count - 1, count: count)
    }

    public func pull(_ view: View) -> Pull {
        precondition(view.network === self)
        return source(.read(view), count: view.count)
    }

    public func generate(count: Int, _ function: IndexFunction) -> Pull {
        precondition(count >= 0)
        return source(.generate(count, function.symbol), count: count)
    }

    public func push(into view: View) -> Push {
        precondition(view.network === self)
        return Push(view: view, policy: .overwrite, route: nil)
    }

    public func accumulate(into view: View) -> Push {
        precondition(view.network === self)
        return Push(view: view, policy: .add, route: nil)
    }

    public func discard(intoDomain view: View) -> Push {
        precondition(view.network === self)
        return Push(view: view, policy: .discard, route: nil)
    }
}
