// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Ears",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Ears", targets: ["Ears"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Ears", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .testTarget(name: "EarsTests", dependencies: ["Ears"]),
    ],
    swiftLanguageModes: [.v6]
)
