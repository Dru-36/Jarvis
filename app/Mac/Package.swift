// swift-tools-version: 6.2
import PackageDescription

let parts: [Target.Dependency] = [
    .product(name: "JarvisCore", package: "Core"),
    .product(name: "Sessions", package: "Sessions"),
    .product(name: "Projects", package: "Projects"),
    .product(name: "Brain", package: "Brain"),
    .product(name: "Deep", package: "Deep"),
    .product(name: "Memory", package: "Memory"),
    .product(name: "Voice", package: "Voice"),
    .product(name: "Ears", package: "Ears"),
    .product(name: "Talk", package: "Talk"),
    .product(name: "Work", package: "Work"),
]

let package = Package(
    name: "Mac",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Jarvis", targets: ["Jarvis"])],
    dependencies: ["Core", "Sessions", "Projects", "Brain", "Deep", "Memory", "Voice", "Ears", "Talk", "Work"].map { .package(path: "../\($0)") },
    targets: [
        .executableTarget(name: "Jarvis", dependencies: parts),
        .testTarget(name: "MacTests", dependencies: ["Jarvis"] + parts),
    ],
    swiftLanguageModes: [.v6]
)
