// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FrameKit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "FrameKit", targets: ["FrameKit"]),
        .library(name: "FrameKitNode", targets: ["FrameKitNode"]),
        .library(name: "FrameKitYoga", targets: ["FrameKitYoga"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/facebook/yoga.git",
            revision: "62721f25844f01a5a3a62c3b140096aa21223f4f"
        )
    ],
    targets: [
        .target(name: "FrameKit"),
        .target(name: "FrameKitNode", dependencies: ["FrameKit"]),
        .target(name: "FrameKitYoga", dependencies: [
            "FrameKitNode", .product(name: "yoga", package: "yoga")
        ]),
        .testTarget(name: "NodeTests", dependencies: ["FrameKit", "FrameKitNode", "FrameKitYoga"]),
        .testTarget(name: "FrameKitTests", dependencies: ["FrameKit"])
    ]
)
