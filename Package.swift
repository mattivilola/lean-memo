// swift-tools-version:6.2
// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import PackageDescription

// The official build enforces the licence; a build from source is a community build. See docs/BUILDING.md.
let officialBuild = Context.environment["LEANMEMO_OFFICIAL_BUILD"] == "1"

let package = Package(
    name: "LeanMemo",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LeanMemoCapture", targets: ["LeanMemoCapture"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.7.1"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        // whisper.cpp is built from pinned source by script/build_whisper.sh (also run by script/build_and_run.sh).
        .binaryTarget(name: "whisper", path: ".vendor/whisper.xcframework"),
        .target(
            name: "LeanMemoCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: officialBuild ? [.define("LEANMEMO_OFFICIAL_BUILD")] : []
        ),
        .target(name: "LeanMemoCapture", dependencies: ["LeanMemoCore"]),
        .target(name: "LeanMemoAI", dependencies: ["LeanMemoCore"]),
        .target(name: "LeanMemoUI", dependencies: ["LeanMemoCore"], resources: [.process("Resources")]),
        .target(name: "LeanMemoSpeech", dependencies: ["LeanMemoCore"]),
        // Nothing but the worker links whisper.cpp, so a model crash cannot take down the app.
        .target(
            name: "LeanMemoWhisper",
            dependencies: ["LeanMemoSpeech", "whisper"],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Foundation"),
                .linkedLibrary("c++")
            ]
        ),
        .executableTarget(name: "LeanMemoWorker", dependencies: ["LeanMemoSpeech", "LeanMemoWhisper"]),
        .executableTarget(
            name: "LeanMemo",
            dependencies: ["LeanMemoCore", "LeanMemoCapture", "LeanMemoSpeech", "LeanMemoAI", "LeanMemoUI", .product(name: "Sparkle", package: "Sparkle")]),
        .testTarget(name: "LeanMemoCoreTests", dependencies: ["LeanMemoCore"]),
        .testTarget(name: "LeanMemoCaptureTests", dependencies: ["LeanMemoCapture", "LeanMemoCore"]),
        .testTarget(name: "LeanMemoAITests", dependencies: ["LeanMemoAI", "LeanMemoCore"]),
        .testTarget(name: "LeanMemoAppTests", dependencies: ["LeanMemo", "LeanMemoAI", "LeanMemoCore", "LeanMemoUI"]),
        .testTarget(name: "LeanMemoSpeechTests", dependencies: ["LeanMemoSpeech", "LeanMemoWhisper", "LeanMemoWorker", "LeanMemoCore"]),
        .testTarget(name: "LeanMemoUITests", dependencies: ["LeanMemoUI", "LeanMemoCore"])
    ],
    swiftLanguageModes: [.v6]
)
