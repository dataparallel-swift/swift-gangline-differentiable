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
import Testing

@Test func sharedProducerHasOneHDrainAndTwoConsumersOfTheSameLiveSource() throws {
    let program = HandwrittenNetworks.sharedProducer()
    try program.validateStructure()
    guard case let .letBinding(.pull(shared, .endpoint(h)), .sequence(terminals)) = program.body,
          terminals.count == 3,
          case let .terminal(.drain(_, .endpoint(destination), _)) = terminals[0],
          case let .terminal(.reduceTree(square)) = terminals[1],
          case let .terminal(.reduceTree(gathered)) = terminals[2],
          case let .map(.reference(squareSource), _) = square.source,
          case let .gather(.reference(gatherSource), _, _, _) = gathered.source
    else {
        Issue.record("shared producer lost its explicit materialization/sharing shape")
        return
    }
    #expect(h.reads.first?.storage == destination.writes.first?.region.storage)
    #expect(squareSource == shared.id)
    #expect(gatherSource == shared.id)
    #expect(square.scratch.regions.first?.storage == gathered.scratch.regions.first?.storage)
    #expect(program.prettyPrinted.contains("sin(p * $0)"))
    // Binding h's Pull before its write must not become an early data read in SSA.
}

@Test func writeThriceUsesOneResourceWithDistinctOverwriteAndAccumulateEffects() throws {
    let program = HandwrittenNetworks.writeThrice()
    try program.validateStructure()
    guard case let .sequence(terminals) = program.body, terminals.count == 3,
          case let .terminal(.drain(_, .endpoint(first), _)) = terminals[0],
          case let .terminal(.drain(_, .scatter(.endpoint(second), _, _, _), _)) = terminals[1],
          case let .terminal(.drain(_, .endpoint(third), _)) = terminals[2]
    else {
        Issue.record("write-thrice must preserve three ordered writes")
        return
    }
    #expect(first.writes.first?.region.storage == second.writes.first?.region.storage)
    #expect(first.writes.first?.region.storage == third.writes.first?.region.storage)
    guard case .overwrite = first.writes.first?.behavior,
          case .accumulate = second.writes.first?.behavior,
          case .accumulate = third.writes.first?.behavior
    else {
        Issue.record("write-thrice write behavior was changed")
        return
    }
}

