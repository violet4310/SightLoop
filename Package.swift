// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SightLoop",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LoopCore"),
        .executableTarget(name: "SightLoop", dependencies: ["LoopCore"]),
        .executableTarget(name: "WindowCheck", dependencies: ["LoopCore"], path: "Examples/WindowCheck"),
        .testTarget(name: "LoopCoreTests", dependencies: ["LoopCore"])
    ]
)
