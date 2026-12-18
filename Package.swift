// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwitchNET",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SwitchNETCore", targets: ["SwitchNETCore"]),
        .executable(name: "SwitchNET", targets: ["SwitchNET"])
    ],
    targets: [
        .target(name: "SwitchNETCore"),
        .executableTarget(name: "SwitchNET", dependencies: ["SwitchNETCore"]),
        .testTarget(name: "SwitchNETCoreTests", dependencies: ["SwitchNETCore"])
    ]
)
