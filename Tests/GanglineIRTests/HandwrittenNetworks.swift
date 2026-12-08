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

import GanglineIR

/// Kernel bodies inside already-established buffer borrows. These are direct AST
/// constructions, not a source frontend, numerical implementation or SSA output.
enum HandwrittenNetworks {
    static func sharedProducer(chunkCount: Int? = nil) -> Program {
        let n = Network("sharedProducer")
        let x = n.buffer("x")
        let h = n.buffer("h")
        let y0 = n.buffer("y0")
        let y1 = n.buffer("y1")
        let scratch = n.buffer("scratch", workspace: true)
        let p = n.parameter("p")
        let indices = n.parameter("indices")
        let shape = n.parameter("shape")
        let gatheredShape = n.parameter("gatheredShape")
        let shared: PullBinding = n.local("shared")
        let producer = PullExpression.map(
            source: n.pull(x, shape: n.use(shape)),
            transform: n.fragment("{ sin(p * $0) }", [p])
        )
        let workspace = Workspace(n.fragment("scratch.storage", [scratch.binding]), regions: [n.whole(scratch)])
        func reduction(_ source: PullExpression, into output: Buffer) -> Statement {
            let reduction = Reduction(
                source: source,
                initial: code("0"),
                combining: code("{ $0 + $1 }"),
                output: n.push(output, shape: code("Shape<0>([])")),
                scratch: workspace,
                execution: n.execution,
                semantics: .addition
            )
            if let chunkCount {
                return .terminal(.reduceChunks(reduction, chunkCount: code(String(chunkCount))))
            }
            return .terminal(.reduceTree(reduction))
        }
        // Deliberately construct the h source before the producer writes h.
        // It remains a live borrowed source, not a snapshot of the initial h.
        return n.program(.letBinding(
            .pull(shared, n.pull(h, shape: n.use(shape))),
            body: .sequence([
                .terminal(.drain(source: producer, destination: n.push(h, shape: n.use(shape)), execution: n.execution)),
                reduction(.map(source: .reference(shared.id), transform: code("{ $0 * $0 }")), into: y0),
                reduction(.gather(
                    source: .reference(shared.id),
                    shape: n.use(gatheredShape),
                    index: n.fragment("{ Index([indices[$0[0]]]) }", [indices]),
                    routing: RoutingContract(key: "indices", inBounds: .supplied("wrapper validates indices"))
                ), into: y1),
            ])
        ))
    }

    /// A source constructed before the branch reads x after the join. If flag is
    /// false it sees the original contents; otherwise it sees the overwrite.
    static func conditionalOverwrite() -> Program {
        let n = Network("conditionalOverwrite")
        let input = n.buffer("input")
        let x = n.buffer("x")
        let output = n.buffer("output")
        let flag = n.parameter("flag")
        let source: PullBinding = n.local("source")
        return n.program(.letBinding(.pull(source, n.pull(x)), body: .sequence([
            .conditional(
                condition: .reference(flag.id),
                then: .terminal(.drain(source: n.pull(input), destination: n.push(x), execution: n.execution)),
                else: .sequence([])
            ),
            .terminal(.drain(source: .reference(source.id), destination: n.push(output), execution: n.execution)),
        ])))
    }

    /// Validate passive CSR offsets, construct a lazy reduction, overwrite its
    /// source, then consume the segment results twice without materializing them.
    static func segmentedProducer() -> Program {
        let n = Network("segmentedProducer")
        let input = n.buffer("input")
        let replacement = n.buffer("replacement")
        let first = n.buffer("first")
        let second = n.buffer("second")
        let offsets = n.parameter("offsets")
        let sourceCount = n.parameter("sourceCount")
        let totals: PullBinding = n.local("totals")
        let reduction = PullExpression.segmentedReduce(source: n.pull(input), offsets: n.use(offsets),
                                                       initial: code("0"), combining: code("{ $0 + $1 }"), semantics: .addition)
        return n.program(.sequence([
            .check(n.fragment("try validateOffsets(offsets, sourceCount)", [offsets, sourceCount]), reads: []),
            .letBinding(.pull(totals, reduction), body: .sequence([
                .terminal(.drain(source: n.pull(replacement), destination: n.push(input), execution: n.execution)),
                .terminal(.drain(
                    source: .map(source: .reference(totals.id), transform: code("{ $0 * 2 }")),
                    destination: n.push(first),
                    execution: n.execution
                )),
                .terminal(.drain(source: .reference(totals.id), destination: n.push(second), execution: n.execution)),
            ])),
        ]))
    }

    static func writeThrice() -> Program {
        let n = Network("writeThrice")
        let x = n.buffer("x")
        let contributions = n.buffer("contributions")
        let increments = n.buffer("increments")
        let output = n.buffer("output")
        let indices = n.parameter("indices")
        let shape = n.parameter("shape")
        let contributionShape = n.parameter("contributionShape")
        return n.program(.sequence([
            .terminal(.drain(source: n.pull(x, shape: n.use(shape)), destination: n.push(output, shape: n.use(shape)), execution: n.execution)),
            .terminal(.drain(source: n.pull(contributions, shape: n.use(contributionShape)), destination:
                .scatter(
                    destination: n.push(output, shape: n.use(shape), behavior: .accumulate),
                    shape: n.use(contributionShape),
                    index: n.fragment("{ Index([indices[$0[0]]]) }", [indices]),
                    routing: RoutingContract(key: "indices", inBounds: .supplied("wrapper validates indices"))
                ),
                execution: n.execution)),
            .terminal(.drain(
                source: n.pull(increments, shape: n.use(shape)),
                destination: n.push(output, shape: n.use(shape), behavior: .accumulate),
                execution: n.execution
            )),
        ]))
    }

    static func routedOverwrite() -> Program {
        let n = Network("routedOverwrite")
        let input = n.buffer("input")
        let output = n.buffer("output")
        let route = n.parameter("positions")
        let shape = n.parameter("shape")
        let destination = PushExpression.scatter(
            destination: n.push(output),
            shape: n.use(shape),
            index: n.fragment("{ [positions[$0[0]]] }", [route]),
            routing: n.routing("positions", injective: true)
        )
        return n.program(.terminal(.drain(source: n.pull(input), destination: destination, execution: n.execution)))
    }

    static func componentOverwrite() -> Program {
        let n = Network("componentOverwrite")
        let input = n.buffer("input")
        let pairs = n.buffer("pairs")
        let shape = n.parameter("shape")
        let components = StorageRegion(
            pairs.resource.id,
            mapping: code("{ index in (element: index[0], component: 1) }"),
            view: ViewContract(selection: .component("second"), coverage: .partial,
                               physicalAccess: .enclosingElement,
                               retarget: code("PairView.retargetCotangent"))
        )
        let destination = PushExpression.endpoint(PushEndpoint(
            n.fragment("pairs.second", [pairs.binding]),
            shape: n.use(shape),
            reads: [n.whole(pairs)],
            writes: [StorageWrite(components, .overwrite)]
        ))
        let execution = Execution(backend: code(".sequential()"),
                                  accessSafety: .serial(.supplied("serial component adapter")),
                                  overlapSafety: .supplied("the endpoint reads each pair to preserve its first component"))
        return n.program(.terminal(.drain(source: n.pull(input), destination: destination, execution: execution)))
    }
}

struct Buffer {
    let binding: ValueBinding
    let resource: StorageResource
}

/// Test-only spelling helpers. Parameters represent already-borrowed buffer
/// handles/views; allocation, validation and borrowing live outside these bodies.
final class Network {
    let name: String
    var parameters: [Parameter] = []
    var storage: [StorageResource] = []
    var nextSymbol = 0
    let execution = Execution(backend: code(".sequential()"), accessSafety: .serial(.supplied("sequential backend")))

    init(_ name: String) {
        self.name = name
    }

    func local<E>(_ name: String) -> Binding<E> {
        defer { nextSymbol += 1 }
        return Binding(SymbolID(nextSymbol), name)
    }

    func parameter(_ name: String) -> ValueBinding {
        let binding: ValueBinding = local(name)
        parameters.append(.value(binding))
        return binding
    }

    func buffer(_ name: String, workspace: Bool = false) -> Buffer {
        let binding = parameter(name)
        let resource = StorageResource(StorageID(storage.count), name,
                                       provenance: workspace ? .workspace(binding.id) : .borrowed(binding.id))
        storage.append(resource)
        return Buffer(binding: binding, resource: resource)
    }

    func fragment(_ source: String, _ bindings: [ValueBinding]) -> SwiftFragment {
        code(source, captures: Dictionary(uniqueKeysWithValues: bindings.map { ($0.name, $0.id) }))
    }

    func use(_ binding: ValueBinding) -> SwiftFragment {
        fragment(binding.name, [binding])
    }

    func whole(_ buffer: Buffer) -> StorageRegion {
        StorageRegion(buffer.resource.id, mapping: code("{ index in index }"),
                      view: ViewContract(key: "wholeElements", selection: .wholeElements, coverage: .full,
                                         physicalAccess: .disjointElements,
                                         retarget: code("WholeElementView.retargetCotangent")))
    }

    func pull(_ buffer: Buffer, shape: SwiftFragment? = nil) -> PullExpression {
        .endpoint(PullEndpoint(fragment(buffer.binding.name + ".source", [buffer.binding]), shape: shape, reads: [whole(buffer)]))
    }

    func push(_ buffer: Buffer, shape: SwiftFragment? = nil, behavior: WriteBehavior = .overwrite) -> PushExpression {
        let member = switch behavior {
        case .accumulate: ".accumulating"
        default: ".sink"
        }
        return .endpoint(PushEndpoint(fragment(buffer.binding.name + member, [buffer.binding]), shape: shape,
                                      writes: [StorageWrite(whole(buffer), behavior)]))
    }

    func routing(_ field: String, injective: Bool = false) -> RoutingContract {
        RoutingContract(key: field, inBounds: .supplied("topology constructor validates bounds"),
                        injective: injective ? .supplied("topology constructor validates unique targets") : .unknown,
                        coverage: injective ? .partial : .unknown)
    }

    func program(_ body: Statement) -> Program {
        let relations = storage.indices.flatMap { i in
            storage.indices.filter { $0 > i }.map { j in
                DisjointStorage(storage[i].id, storage[j].id,
                                evidence: .supplied("wrapper supplies distinct non-overlapping buffer ranges"))
            }
        }
        return Program(name: name, parameters: parameters, storage: storage, disjointStorage: relations, body: body)
    }
}
