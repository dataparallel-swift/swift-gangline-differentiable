// swift-tools-version: 6.2

import Foundation
import PackageDescription

let environment = ProcessInfo.processInfo.environment

let ganglineDependency: Package.Dependency = environment["GANGLINE_PATH"].map {
    .package(name: "swift-gangline", path: $0)
} ?? .package(url: "https://github.com/dataparallel-swift/swift-gangline.git", exact: "0.1.0")

let includeSwiftADControls = environment["GANGLINE_SWIFT_AD_CONTROLS"] == "1"
let swiftADDependencies: [Package.Dependency] = includeSwiftADControls ? [
    .package(name: "swift-differentiation",
             path: environment["SWIFT_DIFFERENTIATION_PATH"] ?? "../../swift-differentiation"),
] : []
let swiftADTargets: [Target] = includeSwiftADControls ? [
    .target(name: "SwiftADControls",
            dependencies: [.product(name: "Differentiation", package: "swift-differentiation")],
            path: "Benchmarks/SwiftADControls"),
    .executableTarget(name: "SwiftADControlBenchmark", dependencies: ["SwiftADControls", "SplitBenchmarkSupport"],
                      path: "Benchmarks/SwiftAD"),
    .testTarget(name: "SwiftADControlTests", dependencies: ["SwiftADControls", "UpstreamSplitReference"]),
] : []
let swiftADProducts: [Product] = includeSwiftADControls ? [
    .executable(name: "SwiftADControlBenchmark", targets: ["SwiftADControlBenchmark"]),
] : []

let package = Package(
    name: "swift-gangline-differentiable",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "UpstreamSplitBenchmark", targets: ["UpstreamSplitBenchmark"]),
    ] + swiftADProducts,
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "602.0.0"),
        ganglineDependency,
    ] + swiftADDependencies,
    targets: [
        .target(name: "GanglineIR", dependencies: [
            .product(name: "SwiftSyntax", package: "swift-syntax"),
        ]),
        .testTarget(name: "GanglineIRTests", dependencies: [
            "GanglineIR",
            .product(name: "SwiftParser", package: "swift-syntax"),
        ]),
        .executableTarget(name: "SpecializationProbe", dependencies: [
            .product(name: "Gangline", package: "swift-gangline"),
            .product(name: "GanglineSequential", package: "swift-gangline"),
        ], path: "Benchmarks/SpecializationProbe"),
        .executableTarget(name: "ReductionProbe", dependencies: [
            .product(name: "Gangline", package: "swift-gangline"),
            .product(name: "GanglineSequential", package: "swift-gangline"),
        ], path: "Benchmarks/ReductionProbe"),
        .target(name: "SplitBenchmarkSupport", path: "Benchmarks/Support"),
        .target(
            name: "UpstreamSplitReference",
            dependencies: [
                .product(name: "Gangline", package: "swift-gangline"),
                .product(name: "GanglineSequential", package: "swift-gangline"),
            ],
            path: "Benchmarks/Reference"
        ),
        .executableTarget(name: "UpstreamSplitBenchmark", dependencies: ["UpstreamSplitReference", "SplitBenchmarkSupport"],
                          path: "Benchmarks/SharedNonlinear"),
        .testTarget(name: "UpstreamSplitReferenceTests", dependencies: [
            "UpstreamSplitReference",
            .product(name: "Gangline", package: "swift-gangline"),
            .product(name: "GanglineSequential", package: "swift-gangline"),
        ]),
    ] + swiftADTargets,
    swiftLanguageModes: [.v6]
)
