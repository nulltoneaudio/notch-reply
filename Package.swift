// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NotchReply",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NotchReply", targets: ["NotchReply"]),
        .executable(name: "notch", targets: ["notch"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
    ],
    targets: [
        .target(name: "NotchShared"),
        .executableTarget(
            name: "NotchReply",
            dependencies: ["NotchShared", .product(name: "SwiftTerm", package: "SwiftTerm")]
        ),
        .executableTarget(name: "notch", dependencies: ["NotchShared"]),
    ]
)
