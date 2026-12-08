// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import BakeoffCore
import Foundation

/// Lean Memo's checkout layout: models, datasets and results live in the git-ignored `internal/bakeoff`.
struct Workspace {
    let internalDirectory: URL

    var modelsDirectory: URL { internalDirectory.appendingPathComponent("models") }
    var resultsDirectory: URL { internalDirectory.appendingPathComponent("results") }

    /// Finds `internal/bakeoff` by walking up from the current directory to the repository root.
    static func locate() throws -> Workspace {
        var directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        while true {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Tools/bakeoff/Package.swift").path) {
                return Workspace(internalDirectory: directory.appendingPathComponent("internal/bakeoff"))
            }
            let parent = directory.deletingLastPathComponent()
            if parent == directory { throw ToolError("run bakeoff inside the Lean Memo checkout, or pass --models-dir and --out") }
            directory = parent
        }
    }
}

struct ToolError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
