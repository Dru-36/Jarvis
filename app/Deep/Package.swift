// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Deep",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Deep", targets: ["Deep"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Deep", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .testTarget(name: "DeepTests", dependencies: ["Deep"]),
    ],
    swiftLanguageModes: [.v6]
)
