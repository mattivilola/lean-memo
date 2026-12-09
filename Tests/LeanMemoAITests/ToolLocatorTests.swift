// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoAI

@Suite struct ToolLocatorTests {
    private let home = "/Users/anna"

    private func locator(_ files: FakeFileSystem) -> ToolLocator {
        ToolLocator(fileSystem: files, home: home)
    }

    @Test func theFoldersAreSearchedInTheirFixedOrder() {
        let folders = [
            "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin", "\(home)/.volta/bin", "\(home)/.bun/bin",
            "\(home)/.nvm/versions/node/v22.1.0/bin",
        ]
        var files = FakeFileSystem(executables: Set(folders.map { "\($0)/codex" }), folders: ["\(home)/.nvm/versions/node": ["v22.1.0"]])
        for folder in folders {
            #expect(locator(files).locate(.codex, chosenPath: nil)?.path == "\(folder)/codex")
            files.executables.remove("\(folder)/codex")
        }
        #expect(locator(files).locate(.codex, chosenPath: nil) == nil)
    }

    @Test func eachKindIsLookedForUnderItsOwnCommand() {
        let files = FakeFileSystem(executables: ["/opt/homebrew/bin/agy", "/usr/local/bin/codex"])
        #expect(locator(files).locate(.antigravity, chosenPath: nil)?.path == "/opt/homebrew/bin/agy")
        #expect(locator(files).locate(.codex, chosenPath: nil)?.path == "/usr/local/bin/codex")
    }

    @Test func thePersonsChoiceWinsWhenItIsAnExecutableFile() {
        let files = FakeFileSystem(executables: ["/Applications/Tools/my-codex", "\(home)/.local/bin/codex"])
        #expect(locator(files).locate(.codex, chosenPath: "/Applications/Tools/my-codex")?.path == "/Applications/Tools/my-codex")
    }

    @Test func aChoiceThatCannotBeRunIsPassedOver() {
        let files = FakeFileSystem(executables: ["\(home)/.local/bin/codex"])
        #expect(locator(files).locate(.codex, chosenPath: "/gone/codex")?.path == "\(home)/.local/bin/codex")
        #expect(locator(FakeFileSystem()).locate(.codex, chosenPath: "/gone/codex") == nil)
    }

    @Test func theHighestNodeVersionOfNvmComesFirstByNumberNotByLetters() {
        let files = FakeFileSystem(
            executables: [
                "\(home)/.nvm/versions/node/v9.0.0/bin/agy", "\(home)/.nvm/versions/node/v22.1.0/bin/agy",
                "\(home)/.nvm/versions/node/v18.20.4/bin/agy",
            ],
            folders: ["\(home)/.nvm/versions/node": ["v9.0.0", "v22.1.0", "v18.20.4"]])
        #expect(locator(files).locate(.antigravity, chosenPath: nil)?.path == "\(home)/.nvm/versions/node/v22.1.0/bin/agy")
    }

    @Test func aNodeVersionWithoutTheToolIsSkipped() {
        let files = FakeFileSystem(
            executables: ["\(home)/.nvm/versions/node/v18.20.4/bin/agy"],
            folders: ["\(home)/.nvm/versions/node": ["v22.1.0", "v18.20.4"]])
        #expect(locator(files).locate(.antigravity, chosenPath: nil)?.path == "\(home)/.nvm/versions/node/v18.20.4/bin/agy")
    }

    @Test func nothingIsFoundWhereThereIsNothing() {
        #expect(locator(FakeFileSystem()).locate(.codex, chosenPath: nil) == nil)
        #expect(locator(FakeFileSystem(executables: ["/usr/bin/codex", "/bin/agy"])).locate(.codex, chosenPath: nil) == nil)
    }

    @Test func theServerKindHasNoTool() {
        #expect(locator(FakeFileSystem(executables: ["/usr/local/bin/"])).locate(.server, chosenPath: "/usr/local/bin/") == nil)
    }

    @Test func theDiskFileSystemTellsFilesFromFolders() async throws {
        try await withTemporaryDirectory { directory in
            let runnable = directory.appending(path: "runnable")
            let plain = directory.appending(path: "plain")
            try Data("#!/bin/sh\n".utf8).write(to: runnable)
            try Data("text".utf8).write(to: plain)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runnable.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plain.path)
            let disk = DiskFileSystem()
            #expect(disk.isExecutableFile(atPath: runnable.path))
            #expect(!disk.isExecutableFile(atPath: plain.path))
            #expect(!disk.isExecutableFile(atPath: directory.path))
            #expect(!disk.isExecutableFile(atPath: directory.appending(path: "missing").path))
            #expect(disk.contentsOfDirectory(atPath: directory.path).sorted() == ["plain", "runnable"])
            #expect(disk.contentsOfDirectory(atPath: directory.appending(path: "missing").path).isEmpty)
        }
    }
}
