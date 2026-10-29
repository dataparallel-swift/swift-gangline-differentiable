// swift-tools-version: 6.2

import Foundation
import PackageDescription

/// Local working trees are intentional until the required APIs have releases.
let environment = ProcessInfo.processInfo.environment

let package = Package(
    name: "swift-gangline-differentiable",
    platforms: [.macOS("26.0")],
    products: [
    ],
    dependencies: [
        .package(name: "swift-gangline", path: environment["GANGLINE_PATH"] ?? "../swift-gangline"),
        .package(name: "swift-multiarray", path: environment["MULTIARRAY_PATH"] ?? "../../swift-multiarray"),
    ],
    targets: [
    ],
    swiftLanguageModes: [.v6]
)
