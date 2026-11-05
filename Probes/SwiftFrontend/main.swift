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

import Foundation

func typedDeclaration(builder: Bool) -> Declaration {
    let p = Program()
    let a = p.external("a", count: 4)
    let b = p.external("b", count: 4)
    let out = p.external("out", count: 3)
    let early = ReadSource(a, in: p)
    let shared = early.map(.twice)
    // A second, equal-looking declaration remains distinct. It is unused and is
    // never lowered by this retained-tree frontend.
    precondition(shared.id != early.map(.twice).id)
    if builder {
        p.record {
            GenerateSource(4, .iota, in: p).into(.overwrite(a))
            shared.into(.overwrite(b))
            shared.gather([2, 0, 2, 1]).into(.add(out).scatter([0, 1, 0, nil]))
            ReadSource(b, in: p).map(.plusOne).into(.overwrite(a))
            // Static host control: a single drain is unrolled during capture.
            for _ in 0 ..< 1 {
                GenerateSource(4, .zero, in: p).into(.overwrite(b))
            }
            if builder {
                shared.into(.discard(a))
            } else {
                ReadSource(b, in: p).into(.discard(b))
            }
        }
    } else {
        p.record(GenerateSource(4, .iota, in: p).into(.overwrite(a)))
        p.record(shared.into(.overwrite(b)))
        p.record(shared.gather([2, 0, 2, 1]).into(.add(out).scatter([0, 1, 0, nil])))
        p.record(ReadSource(b, in: p).map(.plusOne).into(.overwrite(a)))
        p.record(GenerateSource(4, .zero, in: p).into(.overwrite(b)))
        p.record(shared.into(.discard(a)))
    }
    return p.declaration
}

func handleDeclaration() -> Declaration {
    let p = Program()
    let a = p.external("a", count: 4)
    let b = p.external("b", count: 4)
    let out = p.external("out", count: 3)
    let early = SourceHandle.read(a, in: p)
    let shared = early.map(.twice)
    precondition(shared.id != early.map(.twice).id)
    p.record(SourceHandle.generate(4, .iota, in: p).into(.overwrite(a)))
    p.record(shared.into(.overwrite(b)))
    p.record(shared.gather([2, 0, 2, 1]).into(.add(out).scatter([0, 1, 0, nil])))
    p.record(SourceHandle.read(b, in: p).map(.plusOne).into(.overwrite(a)))
    p.record(SourceHandle.generate(4, .zero, in: p).into(.overwrite(b)))
    p.record(shared.into(.discard(a)))
    return p.declaration
}

let declaration: Declaration
switch CommandLine.arguments.dropFirst().first {
case "typed": declaration = typedDeclaration(builder: false)
case "builder": declaration = typedDeclaration(builder: true)
case "handles": declaration = handleDeclaration()
default: fatalError("Expected typed, builder or handles")
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try FileHandle.standardOutput.write(encoder.encode(declaration))
