// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "EchoReadVerification", platforms: [.macOS(.v14)], dependencies: [.package(path: "..")], targets: [.executableTarget(name: "Verify", dependencies: [.product(name: "EchoReadCore", package: "EchoRead")])])
