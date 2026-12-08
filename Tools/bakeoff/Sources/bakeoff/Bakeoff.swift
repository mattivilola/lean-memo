// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import ArgumentParser

@main
struct Bakeoff: AsyncParsableCommand {
    static let version = "0.1.0"

    static let configuration = CommandConfiguration(
        commandName: "bakeoff",
        abstract: "Compares speech-to-text engines on your own recordings.",
        version: version,
        subcommands: [Models.self, Fetch.self, Run.self, Draft.self, RunOne.self])
}
