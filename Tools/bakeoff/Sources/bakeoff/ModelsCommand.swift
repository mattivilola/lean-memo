// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import ArgumentParser
import BakeoffCore
import Foundation

/// Options shared by commands that need models.
struct ModelOptions: ParsableArguments {
    @Option(name: .customLong("models-dir"), help: "Directory with the models. Default: internal/bakeoff/models.")
    var modelsDirectory: String?

    @Option(
        name: .customLong("model"), parsing: .singleValue,
        help: "Use a model at PATH for engine ID, written ID=PATH. Repeatable. For C and D give the ggml file.")
    var overrides: [String] = []

    func locator() throws -> ModelLocator {
        let directory =
            try modelsDirectory.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? Workspace.locate().modelsDirectory
        return try ModelLocator(modelsDirectory: directory, overrides: overrides)
    }
}

struct Models: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Lists the engines and whether their models are present.")

    @OptionGroup var options: ModelOptions

    func run() throws {
        let locator = try options.locator()
        print("Models directory: \(locator.modelsDirectory.path)\n")
        for spec in EngineSpec.all {
            let url = locator.url(for: spec)
            let present = locator.isPresent(spec)
            let size = present ? FileDigest.size(of: url) : spec.approximateBytes
            print("\(spec.id)  \(spec.title)  [\(spec.runtime), \(spec.license)]")
            print("    present:  \(present ? "yes" : "no")")
            print("    location: \(url.path)")
            print("    size:     \(Self.format(size))\(present ? " on disk" : " (expected download)")")
            print("    fetch:    \(spec.fetchCommand)")
        }
    }

    static func format(_ bytes: Int64) -> String {
        String(format: "%.2f GB", Double(bytes) / 1e9)
    }
}
