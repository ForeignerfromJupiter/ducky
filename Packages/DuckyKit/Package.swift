// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DuckyKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DuckyKit", targets: ["DuckyKit"]),
    ],
    targets: [
        .target(name: "DuckyKit"),
        .testTarget(name: "DuckyKitTests", dependencies: ["DuckyKit"]),
    ]
)
