// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HologramControl",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "HologramCore", targets: ["HologramCore"]),
        .executable(name: "HologramControl", targets: ["HologramControl"]),
    ],
    targets: [
        .target(name: "HologramCore"),
        .executableTarget(name: "HologramControl", dependencies: ["HologramCore"]),
        .testTarget(name: "HologramCoreTests", dependencies: ["HologramCore"]),
    ]
)
