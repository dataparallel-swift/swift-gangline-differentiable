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

/// Named scalar code shared by the declaration executable and emitted program.
enum ScalarFunctions {
    static func iota(_ i: Int) -> Double {
        Double(i + 1)
    }

    static func zero(_: Int) -> Double {
        0
    }

    static func twice(_ x: Double) -> Double {
        x * 2
    }

    static func plusOne(_ x: Double) -> Double {
        x + 1
    }
}
