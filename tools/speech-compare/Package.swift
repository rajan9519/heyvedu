// swift-tools-version: 6.2
import PackageDescription

// Separate from the app so it builds without MLX. Keep FluidAudio on the app's version.
let package = Package(
    name: "speech-compare",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8"),
    ],
    targets: [
        .executableTarget(
            name: "speech-compare",
            dependencies: ["FluidAudio"],
            swiftSettings: [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]),
    ])
