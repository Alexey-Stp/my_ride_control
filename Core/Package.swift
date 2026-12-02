// swift-tools-version: 6.0
import PackageDescription

// BridgeCore holds every rule of the Bridge. It uses only the Swift standard
// library, so it builds and tests on Linux as well as on Apple platforms.
let package = Package(
    name: "Core",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BridgeCore", targets: ["BridgeCore"]),
    ],
    targets: [
        .target(name: "BridgeCore"),
        .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore"]),
    ]
)
