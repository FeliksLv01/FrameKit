// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Examples",
    platforms: [.macOS(.v13)],
    dependencies: [.package(name: "FrameKit", path: "..")],
    targets: [
        .executableTarget(name: "NodeBench", dependencies: [
            .product(name: "FrameKitNode", package: "FrameKit"),
            .product(name: "FrameKitYoga", package: "FrameKit")
        ], path: "NodeBench"),
        .executableTarget(name: "Gallery", dependencies: ["FrameKit"], path: "Gallery"),
        .executableTarget(name: "ListBench", dependencies: ["FrameKit"], path: "ListBench"),
        .executableTarget(name: "ScrollBench", dependencies: ["FrameKit"], path: "ScrollBench")
    ]
)
