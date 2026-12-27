// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Talk",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Talk", targets: ["Talk"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Talk", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .testTarget(name: "TalkTests", dependencies: ["Talk", .product(name: "JarvisCore", package: "Core")]),
    ],
    swiftLanguageModes: [.v6]
)
