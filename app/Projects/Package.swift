// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Projects",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Projects", targets: ["Projects"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Projects", dependencies: [.product(name: "JarvisCore", package: "Core")]),
        .testTarget(name: "ProjectsTests", dependencies: ["Projects", .product(name: "JarvisCore", package: "Core")]),
    ],
    swiftLanguageModes: [.v6]
)
