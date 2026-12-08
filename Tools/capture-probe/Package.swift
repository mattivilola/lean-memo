// swift-tools-version:6.2
// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "capture-probe",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "capture-probe",
            dependencies: [.product(name: "LeanMemoCapture", package: "leanmemo-app")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
