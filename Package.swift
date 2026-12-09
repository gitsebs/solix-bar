// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SolixBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SolixCore", targets: ["SolixCore"]),
        .executable(name: "SolixBar", targets: ["SolixBar"])
    ],
    targets: [
        .target(
            name: "SolixCore",
            path: "Sources/SolixCore"
        ),
        .executableTarget(
            name: "SolixBar",
            dependencies: ["SolixCore"],
            path: "Sources/SolixBar"
        ),
        .testTarget(
            name: "SolixCoreTests",
            dependencies: ["SolixCore"],
            path: "Tests/SolixCoreTests"
        )
    ]
)
