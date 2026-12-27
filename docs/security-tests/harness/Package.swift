// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "voicebox", platforms: [.macOS("26.0")],
  dependencies: [.package(path: "../../quarantine/FluidAudio", traits: ["TTS"])],
  targets: [.executableTarget(name: "voicebox", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")], swiftSettings: [.swiftLanguageMode(.v5)])])
