// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StickMaker",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "StickCore"),
        .executableTarget(name: "StickMaker", dependencies: ["StickCore"]),
        .testTarget(name: "StickCoreTests", dependencies: ["StickCore"]),
    ]
)
