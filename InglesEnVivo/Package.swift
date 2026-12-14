// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Connection",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Connection", path: "Sources/InglesEnVivo"),
        .testTarget(name: "ConnectionTests", dependencies: ["Connection"])
    ]
)
