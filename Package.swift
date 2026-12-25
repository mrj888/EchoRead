// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "EchoRead", platforms: [.macOS(.v14), .iOS(.v17)], products: [
    .library(name: "EchoReadCore", targets: ["EchoReadCore"]),
    .library(name: "EchoReadKit", targets: ["EchoReadKit"]),
    .executable(name: "EchoReadApp", targets: ["EchoReadApp"])
], dependencies: [
    .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
    .package(url: "https://github.com/k2-fsa/sherpa-onnx", exact: "2.0.4")
], targets: [
    .target(name: "EchoReadCore", dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")], path: "Sources", exclude: ["Library", "Persistence", "Platform", "Reader", "PDFEngine", "Audio", "Annotations", "Sync", "DesignSystem", "Resources"], sources: ["Core", "EPUBEngine", "SpeechEngine", "Search"], linkerSettings: [.linkedLibrary("sqlite3")]),
    .target(name: "EchoReadKit", dependencies: ["EchoReadCore", .product(name: "sherpa-onnx", package: "sherpa-onnx")], path: "Sources", exclude: ["Core", "EPUBEngine", "SpeechEngine", "Search", "Reader/README.md", "PDFEngine", "Audio", "Annotations", "Sync", "DesignSystem", "Resources/README.md"], sources: ["Library", "Persistence", "Platform", "Reader"], resources: [.copy("Resources/Samples"), .copy("Resources/Fonts"), .copy("Resources/Dict")]),
    .executableTarget(name: "EchoReadApp", dependencies: ["EchoReadKit"], path: "App", exclude: ["SparkleUpdater.swift", "EchoRead.entitlements"]),
    .testTarget(name: "EchoReadTests", dependencies: ["EchoReadKit"], path: "Tests", resources: [.copy("Fixtures")])
])
