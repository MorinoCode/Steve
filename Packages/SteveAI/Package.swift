// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SteveAI",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "SteveAI", targets: ["SteveAI"]),
    ],
    dependencies: [
        .package(path: "../SteveCore"),
        .package(path: "../SteveTools"),
        // Real MLX Swift LLM stack (pinned to the 2.x line that ships MLXLLM + MLXLMCommon).
        .package(url: "https://github.com/ml-explore/mlx-swift-examples", exact: "2.29.1"),
    ],
    targets: [
        .target(
            name: "SteveAI",
            dependencies: [
                "SteveCore",
                "SteveTools",
                .product(name: "MLXLLM", package: "mlx-swift-examples"),
                .product(name: "MLXLMCommon", package: "mlx-swift-examples"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SteveAITests",
            dependencies: ["SteveAI", "SteveCore", "SteveTools"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
