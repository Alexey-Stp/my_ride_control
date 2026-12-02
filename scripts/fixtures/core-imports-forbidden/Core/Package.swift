// swift-tools-version: 6.0
// Fixture: BridgeCore takes no package dependencies (SPEC §2.2).
import PackageDescription

let package = Package(
    name: "Core",
    dependencies: [.package(path: "../Elsewhere")],
    targets: [.target(name: "BridgeCore")]
)
