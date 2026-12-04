// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Looma",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LoomaCore", targets: ["LoomaCore"]),
        .executable(name: "Looma", targets: ["Looma"])
    ],
    targets: [
        .target(
            name: "LoomaCore",
            path: "Sources/ShiNian",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "Looma",
            dependencies: ["LoomaCore"],
            path: "Sources/LoomaMain",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "LoomaTests",
            dependencies: ["LoomaCore"],
            path: "Tests/LoomaTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
