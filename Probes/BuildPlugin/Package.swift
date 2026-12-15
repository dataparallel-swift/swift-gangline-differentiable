// swift-tools-version: 6.2
import Foundation
import PackageDescription

let ganglineDependency: Package.Dependency = ProcessInfo.processInfo.environment["GANGLINE_PATH"].map {
    .package(name: "swift-gangline", path: $0)
} ?? .package(url: "https://github.com/dataparallel-swift/swift-gangline.git", exact: "0.1.0")

let package = Package(
    name: "GanglinePluginProbe",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "PluginNumerical", targets: ["PluginNumerical"])],
    dependencies: [
        ganglineDependency,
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
