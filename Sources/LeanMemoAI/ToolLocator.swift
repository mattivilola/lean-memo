// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// The part of the file system that finding a tool looks at, so that it is tested without the real disk.
public protocol ToolFileSystem: Sendable {
    /// True for a file, not a folder, that may be run.
    func isExecutableFile(atPath path: String) -> Bool
    /// The names in a folder; empty when there is no such folder.
    func contentsOfDirectory(atPath path: String) -> [String]
}

public struct DiskFileSystem: ToolFileSystem {
    public init() {}

    public func isExecutableFile(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    public func contentsOfDirectory(atPath path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }
}

/// Finds a subscription tool. The person's own choice wins; otherwise the folders where such tools are usually installed are searched
/// in a fixed order. A login shell is never asked, because Lean Memo does not run one.
public struct ToolLocator: Sendable {
    private let fileSystem: any ToolFileSystem
    private let home: String

    public init(fileSystem: any ToolFileSystem = DiskFileSystem(), home: String = NSHomeDirectory()) {
        self.fileSystem = fileSystem
        self.home = home
    }

    /// The tool's program, or nil when `chosenPath` is not an executable file and the tool is in none of the usual folders.
    public func locate(_ kind: AIProviderKind, chosenPath: String?) -> URL? {
        guard kind.isSubscription else { return nil }
        if let chosenPath, fileSystem.isExecutableFile(atPath: chosenPath) { return URL(filePath: chosenPath) }
        return searchFolders
            .map { "\($0)/\(kind.command)" }
            .first(where: fileSystem.isExecutableFile(atPath:))
            .map { URL(filePath: $0) }
    }

    private var searchFolders: [String] {
        [
            "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin", "\(home)/.volta/bin", "\(home)/.bun/bin",
        ] + nvmFolders
    }

    /// The `bin` folder of each Node version nvm installed, the highest version first.
    private var nvmFolders: [String] {
        let versions = "\(home)/.nvm/versions/node"
        return fileSystem.contentsOfDirectory(atPath: versions)
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { "\(versions)/\($0)/bin" }
    }
}
