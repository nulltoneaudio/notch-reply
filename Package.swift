// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NotchReply",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NotchReply", targets: ["NotchReply"]),
        .executable(name: "notch", targets: ["notch"]),
    ],
    targets: [
        .target(name: "NotchShared"),
        .executableTarget(name: "NotchReply", dependencies: ["NotchShared"]),
        .executableTarget(name: "notch", dependencies: ["NotchShared"]),
    ]
)
