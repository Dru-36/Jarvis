// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sessions",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Sessions", targets: ["Sessions"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Sessions", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .testTarget(name: "SessionsTests", dependencies: ["Sessions", .product(name: "JarvisCore", package: "Core")]),
    ],
    swiftLanguageModes: [.v6]
)
