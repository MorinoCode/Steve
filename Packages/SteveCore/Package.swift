// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SteveCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "SteveCore", targets: ["SteveCore"]),
    ],
    targets: [
        .target(
            name: "SteveCore",
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SteveCoreTests",
            dependencies: ["SteveCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
