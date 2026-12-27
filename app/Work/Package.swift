// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Work",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Work", targets: ["Work"]), .executable(name: "jarvis-gate", targets: ["jarvis-gate"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Work", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .executableTarget(name: "jarvis-gate"),
        .testTarget(name: "WorkTests", dependencies: ["Work", "jarvis-gate", .product(name: "JarvisCore", package: "Core")]),
    ],
    swiftLanguageModes: [.v6]
)
