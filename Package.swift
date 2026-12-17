// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MemoryBar",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MemoryBar", path: "Sources", resources: [.process("Resources")]),
        .testTarget(name: "MemoryBarTests", dependencies: ["MemoryBar"], path: "Tests")
    ]
)
