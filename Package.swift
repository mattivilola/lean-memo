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
        .target(
            name: "LeanMemoCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: officialBuild ? [.define("LEANMEMO_OFFICIAL_BUILD")] : []
        ),
        .target(name: "LeanMemoCapture", dependencies: ["LeanMemoCore"]),
        .target(name: "LeanMemoUI", dependencies: ["LeanMemoCore"], resources: [.process("Resources")]),
        .executableTarget(
            name: "LeanMemo",
            dependencies: ["LeanMemoCore", "LeanMemoCapture", "LeanMemoUI", .product(name: "Sparkle", package: "Sparkle")]),
        .testTarget(name: "LeanMemoCoreTests", dependencies: ["LeanMemoCore"]),
        .testTarget(name: "LeanMemoCaptureTests", dependencies: ["LeanMemoCapture", "LeanMemoCore"]),
        .testTarget(name: "LeanMemoAppTests", dependencies: ["LeanMemo", "LeanMemoCore", "LeanMemoUI"]),
        .testTarget(name: "LeanMemoUITests", dependencies: ["LeanMemoUI", "LeanMemoCore"])
    ],
    swiftLanguageModes: [.v6]
)
