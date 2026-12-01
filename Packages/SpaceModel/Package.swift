// swift-tools-version: 5.9
import PackageDescription

// SpaceModel: a local room frame from two marks on the floor (issue #11) — frame math, mark capture, deviation
// records and the saved layout file. No ARKit, Metal or SwiftUI: everything here runs and is tested on macOS with
// `swift test`. The ray–floor intersection is ScenePath's `intersectFloor` (the same grazing-angle rule as the other
// floor input, docs/INTERACTION.md 6.1).
let package = Package(
    name: "SpaceModel",
    platforms: [.macOS(.v14), .visionOS(.v1)],
    products: [
        .library(name: "SpaceModel", targets: ["SpaceModel"]),
    ],
    dependencies: [
        .package(path: "../ScenePath"),
    ],
    targets: [
        .target(name: "SpaceModel", dependencies: [.product(name: "ScenePath", package: "ScenePath")]),
        .testTarget(name: "SpaceModelTests", dependencies: ["SpaceModel"]),
    ]
)
