// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Portal",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "PortalCore"),
        .executableTarget(name: "Portal", dependencies: ["PortalCore"]),
        .testTarget(name: "PortalCoreTests", dependencies: ["PortalCore"]),
        .testTarget(name: "PortalTests", dependencies: ["Portal","PortalCore"]),
    ]
)
