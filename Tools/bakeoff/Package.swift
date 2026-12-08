// swift-tools-version:6.2
// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import PackageDescription

// The whisper.cpp XCFramework is built from pinned source by script/build_whisper.sh
// at the repository root, because whisper.cpp publishes no Swift package at the pinned version.
let package = Package(
    name: "bakeoff",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.1.1"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.6"),
    ],
    targets: [
        .binaryTarget(name: "whisper", path: "../../.vendor/whisper.xcframework"),
        .target(
            name: "BakeoffCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "bakeoff",
            dependencies: [
                "BakeoffCore",
                "whisper",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Foundation"),
                .linkedLibrary("c++"),
            ]
        ),
        .testTarget(
            name: "BakeoffCoreTests",
            dependencies: ["BakeoffCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
