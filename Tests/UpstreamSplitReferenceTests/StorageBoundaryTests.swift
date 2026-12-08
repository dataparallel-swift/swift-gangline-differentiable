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

import Gangline
import GanglineSequential
import Testing

@Test func collectionPullCanRetainValuesAcrossCallerArrayCoW() {
    var values = [1.0, 2.0, 3.0]
    // This passes values by value; it does not capture the caller's var binding.
    let source = Pull<1, Never, Double>(from: values)
    values.withUnsafeMutableBufferPointer { buffer in
        Push<1, Never, Double>(into: buffer)
            .drain(from: fill(shape: Shape<1>([buffer.count]), repeating: 9), using: .sequential())
    }
    #expect(values == [9, 9, 9])
    #expect(Array(source, using: .sequential()) == [1, 2, 3])
}

@Test func borrowedPointerPullObservesOverwriteAtDrainTime() {
    var values = [1.0, 2.0, 3.0]
    var result = [Double](repeating: 0, count: values.count)
    values.withUnsafeMutableBufferPointer { buffer in
        result.withUnsafeMutableBufferPointer { destination in
            let source = Pull<1, Never, Double>(from: UnsafeBufferPointer(buffer))
            let shape = Shape<1>([buffer.count])
            Push<1, Never, Double>(into: buffer)
                .drain(from: fill(shape: shape, repeating: 9), using: .sequential())
            Push<1, Never, Double>(into: destination).drain(from: source, using: .sequential())
        }
    }
    #expect(result == [9, 9, 9])
}
