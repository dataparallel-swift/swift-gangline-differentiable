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

public typealias Real = Double

public enum ScalarFunctions {
    public static func iota(_ i: Int) -> Real {
        Real(i + 1)
    }

    public static func zero(_: Int) -> Real {
        0
    }

    public static func twice(_ x: Real) -> Real {
        x * 2
    }

    public static func triple(_ x: Real) -> Real {
        x * 3
    }

    public static func plusOne(_ x: Real) -> Real {
        x + 1
    }
}
