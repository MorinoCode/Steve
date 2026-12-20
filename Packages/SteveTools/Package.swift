// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SteveTools",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "SteveTools", targets: ["SteveTools"]),
    ],
    dependencies: [
        .package(path: "../SteveCore"),
    ],
    targets: [
        .target(
            name: "SteveTools",
            dependencies: ["SteveCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SteveToolsTests",
            dependencies: ["SteveTools", "SteveCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
