// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Engine",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "BTEngine", targets: ["BTEngine"])],
    targets: [
        .target(name: "BTEngine", dependencies: ["llama"]),
        .testTarget(name: "BTEngineTests", dependencies: ["BTEngine"]),
        // macOS-only check of the engine against a real GGUF: swift run bt-smoke <model.gguf>
        .executableTarget(name: "bt-smoke", dependencies: ["BTEngine"]),
        // Built by scripts/build-llama.sh; not committed.
        .binaryTarget(name: "llama", path: "llama.xcframework"),
    ]
)
