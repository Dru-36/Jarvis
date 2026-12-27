// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Voice",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "Voice", targets: ["Voice"]),
        .executable(name: "voicebox", targets: ["voicebox"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Vendor/FluidAudio", traits: ["TTS"]),
    ],
    targets: [
        .target(name: "Voice", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        // The only part that links the outside code. It runs locked down, as its own program.
        .executableTarget(
            name: "voicebox",
            dependencies: ["Voice", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "VoiceTests", dependencies: ["Voice"]),
    ]
)
