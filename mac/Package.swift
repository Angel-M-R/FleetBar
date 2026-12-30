// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FleetBar",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "FleetBar", targets: ["FleetBar"])],
    targets: [
        .target(name: "FleetCore"),
        .executableTarget(name: "FleetBar", dependencies: ["FleetCore"]),
        .testTarget(name: "FleetCoreTests", dependencies: ["FleetCore"]),
        .testTarget(name: "FleetBarTests", dependencies: ["FleetBar", "FleetCore"]),
    ]
)
