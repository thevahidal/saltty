// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "saltty",
    platforms: [.macOS(.v14)],
    targets: [
        .binaryTarget(
            name: "GhosttyKit",
            path: "vendor/ghostty/macos/GhosttyKit.xcframework"
        ),
        .executableTarget(
            name: "Saltty",
            dependencies: ["GhosttyKit"],
            resources: [.copy("Resources/theme")],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedLibrary("c++"),
            ]
        ),
        .testTarget(name: "SalttyTests", dependencies: ["Saltty"]),
    ]
)
