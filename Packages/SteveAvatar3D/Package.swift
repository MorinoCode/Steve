// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SteveAvatar3D",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "SteveAvatar3D", targets: ["SteveAvatar3D"]),
    ],
    dependencies: [
        .package(path: "../SteveCore"),
    ],
    targets: [
        .target(
            name: "SteveAvatar3D",
            dependencies: ["SteveCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SteveAvatar3DTests",
            dependencies: ["SteveAvatar3D", "SteveCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
