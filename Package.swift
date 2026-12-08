// swift-tools-version:6.2
// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "LeanMemo",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LeanMemoCapture", targets: ["LeanMemoCapture"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.7.1")
    ],
    targets: [
        .target(name: "LeanMemoCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "LeanMemoCapture", dependencies: ["LeanMemoCore"]),
        .executableTarget(name: "LeanMemo", dependencies: ["LeanMemoCore"]),
        .testTarget(name: "LeanMemoCoreTests", dependencies: ["LeanMemoCore"]),
        .testTarget(name: "LeanMemoCaptureTests", dependencies: ["LeanMemoCapture", "LeanMemoCore"])
    ],
    swiftLanguageModes: [.v6]
)
