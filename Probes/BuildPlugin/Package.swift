// swift-tools-version: 6.2
import Foundation
import PackageDescription

let package = Package(
    name: "GanglinePluginProbe",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "PluginNumerical", targets: ["PluginNumerical"])],
    dependencies: [
        .package(name: "swift-gangline",
                 path: ProcessInfo.processInfo.environment["GANGLINE_PATH"] ?? "../../../swift-gangline"),
    ],
    targets: [
        .target(name: "GanglineDifferentiation"),
        .target(name: "KernelSupport"),
        .target(name: "ProgramDeclaration", dependencies: ["GanglineDifferentiation", "KernelSupport"]),
        .executableTarget(name: "KernelGenerator", dependencies: ["ProgramDeclaration"]),
        .plugin(name: "GenerateGangline", capability: .buildTool(), dependencies: ["KernelGenerator"]),
        .executableTarget(name: "PluginNumerical", dependencies: [
            "KernelSupport",
            .product(name: "Gangline", package: "swift-gangline"),
            .product(name: "GanglineSequential", package: "swift-gangline"),
        ], plugins: ["GenerateGangline"]),
    ],
    swiftLanguageModes: [.v6]
)
