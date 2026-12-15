// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "InkCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "InkCore", targets: ["InkCore"]),
        .library(name: "RoughSwift", targets: ["RoughSwift"]),
    ],
    targets: [
        .target(
            name: "RoughSwift",
            path: "Sources/RoughSwift"
        ),
        .target(
            name: "InkCore",
            dependencies: ["RoughSwift"],
            path: "Sources/InkCore"
        ),
        .testTarget(
            name: "InkCoreTests",
            dependencies: ["InkCore"],
            path: "Tests/InkCoreTests"
        ),
        .testTarget(
            name: "RoughSwiftTests",
            dependencies: ["RoughSwift"],
            path: "Tests/RoughSwiftTests"
        ),
    ]
)
