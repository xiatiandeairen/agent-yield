// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "agent-yield",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "YieldCore"),
        .target(name: "YieldUI", dependencies: ["YieldCore"]),
        .executableTarget(name: "ay", dependencies: ["YieldCore", "YieldUI"]),
        .testTarget(name: "YieldCoreTests", dependencies: ["YieldCore"]),
        .testTarget(name: "YieldUITests", dependencies: ["YieldUI"]),
    ],
    swiftLanguageModes: [.v5]
)
