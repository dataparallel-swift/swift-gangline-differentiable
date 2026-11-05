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
struct GenerateGangline: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target _: Target) throws -> [Command] {
        let tool = try context.tool(named: "KernelGenerator")
        // Explicit inputs also cover declaration/provider edits. This bounded
        // plugin knows its generator targets; a reusable plugin needs a contract
        // for locating the client's declaration tool and its inputs.
        let generatorTargets = ["GanglineDifferentiation", "KernelSupport", "ProgramDeclaration", "KernelGenerator"]
        let inputs = context.package.targets.filter { generatorTargets.contains($0.name) }
            .compactMap { $0 as? SourceModuleTarget }
            .flatMap { $0.sourceFiles.map(\.url) }
        let output = context.pluginWorkDirectoryURL.appendingPathComponent("GeneratedKernel.swift")
        return [.buildCommand(
            displayName: "Generating Gangline network",
            executable: tool.url,
            arguments: [output.path],
            inputFiles: inputs,
            outputFiles: [output]
        )]
    }
}
