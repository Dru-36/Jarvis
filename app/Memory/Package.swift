// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Memory",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Memory", targets: ["Memory"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Memory", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .testTarget(name: "MemoryTests", dependencies: ["Memory", .product(name: "JarvisCore", package: "Core")]),
    ],
    swiftLanguageModes: [.v6]
)
