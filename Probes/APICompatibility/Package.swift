// swift-tools-version: 6.2
import CompilerPluginSupport
import Foundation
import PackageDescription

// Experimental toolchain modules, not a portable swift-syntax dependency setup.
let host = ProcessInfo.processInfo.environment["SWIFT_HOST_LIB"] ?? "/usr/lib/swift/host"
let mode: [SwiftSetting] = ProcessInfo.processInfo.environment["MACRO_CAPTURE"] == "1" ? [.define("MACRO_CAPTURE")] : []
let package = Package(
    name: "APICompatibility",
    platforms: [.macOS("26.0")],
    dependencies: [.package(name: "swift-gangline", path: ProcessInfo.processInfo.environment["GANGLINE_PATH"] ?? "../../../swift-gangline")],
    targets: [
        .target(name: "ScalarSupport"),
        .target(name: "SyntaxSupport", swiftSettings: [.unsafeFlags(["-I", host])],
                linkerSettings: [.unsafeFlags(["-L", host, "-Xlinker", "-rpath", "-Xlinker", host])]),
        .executableTarget(name: "SourceInstrumenter", dependencies: ["SyntaxSupport"], swiftSettings: [.unsafeFlags(["-I", host])],
                          linkerSettings: [.unsafeFlags(["-L", host, "-Xlinker", "-rpath", "-Xlinker", host])]),
        .macro(name: "CaptureMacros", dependencies: ["SyntaxSupport"], swiftSettings: [.unsafeFlags(["-I", host])],
               linkerSettings: [.unsafeFlags(["-L", host, "-Xlinker", "-rpath", "-Xlinker", host])]),
        .target(name: "GanglineDifferentiation", dependencies: ["CaptureMacros", .product(name: "GanglineCore", package: "swift-gangline")]),
        .target(name: "Declaration", dependencies: ["GanglineDifferentiation", "CaptureMacros", "ScalarSupport", .product(name: "GanglineSequential", package: "swift-gangline")], swiftSettings: mode),
        .target(name: "Original", dependencies: ["ScalarSupport", .product(name: "Gangline", package: "swift-gangline"),
                                                 .product(name: "GanglineSequential", package: "swift-gangline")]),
        .executableTarget(name: "Generator", dependencies: ["Declaration", "GanglineDifferentiation"], swiftSettings: mode),
        .plugin(name: "GenerateKernel", capability: .buildTool(), dependencies: ["Generator"]),
        .executableTarget(name: "Check", dependencies: ["Original", "ScalarSupport", .product(name: "Gangline", package: "swift-gangline"),
                                                        .product(name: "GanglineSequential", package: "swift-gangline")],
                          plugins: ["GenerateKernel"]),
    ], swiftLanguageModes: [.v6]
)
