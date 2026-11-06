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

import PackagePlugin

@main
struct GenerateKernel: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target _: Target) throws -> [Command] {
        let tool = try context.tool(named: "Generator")
        let input = context.package.directoryURL.appendingPathComponent("Fixture/Kernel.swift.txt")
        let output = context.pluginWorkDirectoryURL.appendingPathComponent("Generated.swift")
        return [.buildCommand(displayName: "Reifying compatible kernel", executable: tool.url,
                              arguments: [output.path], inputFiles: [input], outputFiles: [output])]
    }
}
