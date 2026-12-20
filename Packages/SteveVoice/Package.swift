// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SteveVoice",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "SteveVoice", targets: ["SteveVoice"]),
    ],
    dependencies: [
        .package(path: "../SteveCore"),
        // On-device neural TTS (Kokoro-82M on Core ML). No MLX dependency.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7"),
    ],
    targets: [
        .target(
            name: "SteveVoice",
            dependencies: [
                "SteveCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            resources: [
                .process("Resources"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SteveVoiceTests",
            dependencies: ["SteveVoice", "SteveCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
