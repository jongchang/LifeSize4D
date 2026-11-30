// swift-tools-version: 5.9
import PackageDescription

// ScenePath: pure-Swift math for G5/G6 interaction (docs/INTERACTION.md) and the scene / path file formats.
// No ARKit, Metal or SwiftUI: everything here runs and is tested on macOS with `swift test`.
let package = Package(
    name: "ScenePath",
    platforms: [.macOS(.v14), .visionOS(.v1)],
    products: [
        .library(name: "ScenePath", targets: ["ScenePath"]),
    ],
    targets: [
        .target(name: "ScenePath"),
        .testTarget(name: "ScenePathTests", dependencies: ["ScenePath"]),
    ]
)
