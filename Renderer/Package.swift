// swift-tools-version: 5.9
import PackageDescription

// SplatCore: .splatv loading, 4D evaluation, sorting, rasterization, grounding (shared by the
// macOS harness, the visionOS app and the iPhone app in AppiOS). SplatHarness: macOS command-line renderer (no signing).
let package = Package(
    name: "SplatCore",
    platforms: [.macOS(.v14), .visionOS(.v1), .iOS(.v17)],
    products: [
        .library(name: "SplatCore", targets: ["SplatCore"]),
        .executable(name: "SplatHarness", targets: ["SplatHarness"]),
    ],
    targets: [
        .target(
            name: "SplatCore",
            resources: [.copy("Shaders/SplatShaders.metal"), .copy("Shaders/EdgeDepthShaders.metal"),
                        .copy("Shaders/CameraShaders.metal")],
            // Hot loops (sort keys, grounding) must be optimized even in Debug app builds.
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
        .executableTarget(name: "SplatHarness", dependencies: ["SplatCore"]),
        .testTarget(name: "SplatCoreTests", dependencies: ["SplatCore"]),
    ]
)
