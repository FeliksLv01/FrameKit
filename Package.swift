// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FrameKit",
    platforms: [.macOS(.v13)],
    products: [.library(name: "FrameKit", targets: ["FrameKit"])],
    targets: [
        .target(name: "FrameKit"),
        .testTarget(name: "FrameKitTests", dependencies: ["FrameKit"])
    ]
)
