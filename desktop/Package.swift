// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MacTools",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MacTools"),
        .testTarget(name: "MacToolsTests", dependencies: ["MacTools"])
    ]
)
