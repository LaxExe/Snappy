// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Snappy",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "SnappyCore", targets: ["SnappyCore"]),
        .executable(name: "Snappy", targets: ["Snappy"]),
        .executable(name: "HitboxTestBench", targets: ["HitboxTestBench"])
    ],
    targets: [
        .target(
            name: "SnappyCore",
            path: "Sources/SnappyCore",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "Snappy",
            dependencies: ["SnappyCore"],
            path: "Sources/SnappyApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "HitboxTestBench",
            path: "Sources/HitboxTestBench",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "SnappyCoreTests",
            dependencies: ["SnappyCore"],
            path: "Tests/SnappyCoreTests"
        )
    ]
)
