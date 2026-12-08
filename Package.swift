// swift-tools-version:6.2
// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "LeanMemo",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "LeanMemoCore"),
        .executableTarget(name: "LeanMemo", dependencies: ["LeanMemoCore"]),
        .testTarget(name: "LeanMemoCoreTests", dependencies: ["LeanMemoCore"])
    ],
    swiftLanguageModes: [.v6]
)
