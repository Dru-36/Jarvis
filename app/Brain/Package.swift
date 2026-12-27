// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Brain",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Brain", targets: ["Brain"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Brain", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .testTarget(name: "BrainTests", dependencies: ["Brain", .product(name: "JarvisCore", package: "Core")]),
    ],
    swiftLanguageModes: [.v6]
)
