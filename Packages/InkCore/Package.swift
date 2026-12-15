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
    ],
    targets: [
        .target(
            name: "InkCore",
            path: "Sources/InkCore"
        ),
        .testTarget(
            name: "InkCoreTests",
            dependencies: ["InkCore"],
            path: "Tests/InkCoreTests"
        ),
    ]
)
