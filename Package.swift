// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Page",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PageCore"),
        .executableTarget(name: "Page", dependencies: ["PageCore"]),
        .testTarget(name: "PageCoreTests", dependencies: ["PageCore"]),
        .testTarget(name: "PageTests", dependencies: ["Page", "PageCore"]),
    ]
)
