// swift-tools-version: 6.0
// Fixture: a target dependency on BridgeCore is not a package dependency.
import PackageDescription

let package = Package(
    name: "Core",
    targets: [
        .target(name: "BridgeCore"),
        .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore"])
    ]
)
