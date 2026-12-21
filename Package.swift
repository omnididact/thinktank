// swift-tools-version:5.9
import PackageDescription

// Core logic lives here so `swift test` runs without the app host.
// The Xcode app target compiles the same files directly (see project.yml).
let package = Package(
    name: "ThinktankCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ThinktankCore", path: "Sources/ThinktankCore"),
        .testTarget(name: "ThinktankCoreTests", dependencies: ["ThinktankCore"], path: "Tests/ThinktankCoreTests",
                    exclude: ["subagent-stream.jsonl"]),
    ]
)
