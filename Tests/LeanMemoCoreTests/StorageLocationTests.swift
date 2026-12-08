// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

/// Fails the move of one named item, as a full disk or a revoked permission would.
private final class FailingMoveFileManager: FileManager {
    struct MoveError: Error {}

    let failing: Set<String>
    /// Items that cannot be moved back out of the destination.
    var failingRollback: Set<String> = []

    init(failing: Set<String>) {
        self.failing = failing
        super.init()
    }

    override func moveItem(at source: URL, to destination: URL) throws {
        let movesBack = source.deletingLastPathComponent().lastPathComponent == "new"
        if movesBack ? failingRollback.contains(source.lastPathComponent) : failing.contains(source.lastPathComponent) {
            throw MoveError()
        }
        try super.moveItem(at: source, to: destination)
    }
}

@Suite struct StorageLocationTests {
    private let fileManager = FileManager.default

    @Test func paths() {
        let location = StorageLocation(root: URL(filePath: "/tmp/root", directoryHint: .isDirectory))
        #expect(location.databaseURL.path == "/tmp/root/Lean Memo.sqlite")
        #expect(location.sessionsDirectory.path == "/tmp/root/Sessions")
        #expect(location.url(forRelativePath: "Sessions/a/b").path == "/tmp/root/Sessions/a/b")
        #expect(StorageLocation.defaultRoot.path.hasSuffix("/Library/Application Support/Lean Memo"))
    }

    @Test func folderNaming() throws {
        try withTemporaryDirectory { root in
            let location = StorageLocation(root: root)
            let path = try location.makeSessionFolder(startedAt: date(), title: "Teams", calendar: utcCalendar, fileManager: fileManager)
            #expect(path == "Sessions/2026-12/2026-12-08 14.00 Teams")
            var isDirectory: ObjCBool = false
            #expect(fileManager.fileExists(atPath: location.url(forRelativePath: path).path, isDirectory: &isDirectory) && isDirectory.boolValue)
        }
    }

    @Test func collisionsGetSuffix() throws {
        try withTemporaryDirectory { root in
            let location = StorageLocation(root: root)
            let paths = try (0..<3).map { _ in
                try location.makeSessionFolder(startedAt: date(), title: "Teams", calendar: utcCalendar, fileManager: fileManager)
            }
            #expect(paths.map { String($0.split(separator: "/").last ?? "") } == [
                "2026-12-08 14.00 Teams", "2026-12-08 14.00 Teams 2", "2026-12-08 14.00 Teams 3",
            ])
        }
    }

    @Test(arguments: [
        ("a/b:c", "abc"),
        ("  lots   of \t space\n", "lots of space"),
        ("..hidden", "hidden"),
        (". . x", "x"),
        ("bell\u{07}ring", "bellring"),
        ("", "Recording"),
        ("///", "Recording"),
        ("...", "Recording"),
    ])
    func sanitizing(input: String, expected: String) {
        #expect(StorageLocation.sanitize(input) == expected)
    }

    @Test func titleIsCappedAtSixtyCharacters() {
        #expect(StorageLocation.sanitize(String(repeating: "a", count: 100)).count == 60)
        #expect(StorageLocation.sanitize(String(repeating: "a", count: 59) + " bbb") == String(repeating: "a", count: 59))
    }

    @Test func cloudSyncDetection() throws {
        try withTemporaryDirectory { home in
            let library = home.appending(path: "Library", directoryHint: .isDirectory)
            #expect(StorageLocation.isCloudSynced(library.appending(path: "Mobile Documents/com~apple~CloudDocs/x"), home: home))
            #expect(StorageLocation.isCloudSynced(library.appending(path: "CloudStorage/Dropbox"), home: home))
            #expect(StorageLocation.isCloudSynced(library.appending(path: "CloudStorage"), home: home))
            #expect(!StorageLocation.isCloudSynced(library.appending(path: "CloudStorageOther"), home: home))
            #expect(!StorageLocation.isCloudSynced(home.appending(path: "Documents"), home: home))
        }
    }

    @Test func cloudSyncDetectionFollowsSymlinks() throws {
        try withTemporaryDirectory { home in
            let target = home.appending(path: "Library/CloudStorage/Drive", directoryHint: .isDirectory)
            try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            let link = home.appending(path: "Link")
            try fileManager.createSymbolicLink(at: link, withDestinationURL: target)
            #expect(StorageLocation.isCloudSynced(link, home: home))
        }
    }

    private func makeSource(in base: URL) throws -> StorageLocation {
        let source = StorageLocation(root: base.appending(path: "old", directoryHint: .isDirectory))
        try fileManager.createDirectory(at: source.sessionsDirectory.appending(path: "2026-12/a"), withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: source.sessionsDirectory.appending(path: "2026-12/a/audio.m4a"))
        try fileManager.createDirectory(at: source.root.appending(path: "Screenshots/2026-12"), withIntermediateDirectories: true)
        try Data("picture".utf8).write(to: source.root.appending(path: "Screenshots/2026-12/shot.heic"))
        for suffix in ["", "-wal", "-shm"] {
            try Data("db\(suffix)".utf8).write(to: source.root.appending(path: "Lean Memo.sqlite\(suffix)"))
        }
        return source
    }

    @Test func moveContentsSucceeds() throws {
        try withTemporaryDirectory { base in
            let source = try makeSource(in: base)
            let destination = StorageLocation(root: base.appending(path: "new/nested", directoryHint: .isDirectory))
            try StorageLocation.moveContents(from: source, to: destination, fileManager: fileManager)
            #expect(try Data(contentsOf: destination.sessionsDirectory.appending(path: "2026-12/a/audio.m4a")) == Data("audio".utf8))
            #expect(try Data(contentsOf: destination.root.appending(path: "Screenshots/2026-12/shot.heic")) == Data("picture".utf8))
            for suffix in ["", "-wal", "-shm"] {
                #expect(try Data(contentsOf: destination.root.appending(path: "Lean Memo.sqlite\(suffix)")) == Data("db\(suffix)".utf8))
            }
            #expect(try fileManager.contentsOfDirectory(atPath: source.root.path).isEmpty)
        }
    }

    @Test func moveContentsWithoutWalFilesOrSessions() throws {
        try withTemporaryDirectory { base in
            let source = StorageLocation(root: base.appending(path: "old", directoryHint: .isDirectory))
            try fileManager.createDirectory(at: source.root, withIntermediateDirectories: true)
            try Data("db".utf8).write(to: source.databaseURL)
            let destination = StorageLocation(root: base.appending(path: "new", directoryHint: .isDirectory))
            try StorageLocation.moveContents(from: source, to: destination, fileManager: fileManager)
            #expect(fileManager.fileExists(atPath: destination.databaseURL.path))
        }
    }

    @Test func moveContentsRefusesDestinationWithDatabaseSessionsOrScreenshots() throws {
        for existing in ["Lean Memo.sqlite", "Sessions", "Screenshots"] {
            try withTemporaryDirectory { base in
                let source = try makeSource(in: base)
                let destination = StorageLocation(root: base.appending(path: "new", directoryHint: .isDirectory))
                try fileManager.createDirectory(at: destination.root.appending(path: existing), withIntermediateDirectories: true)
                #expect(throws: StorageError.destinationNotEmpty) {
                    try StorageLocation.moveContents(from: source, to: destination, fileManager: fileManager)
                }
                #expect(fileManager.fileExists(atPath: source.databaseURL.path))
                #expect(fileManager.fileExists(atPath: source.sessionsDirectory.path))
            }
        }
    }

    @Test func moveContentsAllowsDestinationWithUnrelatedFiles() throws {
        try withTemporaryDirectory { base in
            let source = try makeSource(in: base)
            let destination = StorageLocation(root: base.appending(path: "new", directoryHint: .isDirectory))
            try fileManager.createDirectory(at: destination.root, withIntermediateDirectories: true)
            try Data().write(to: destination.root.appending(path: "notes.txt"))
            try StorageLocation.moveContents(from: source, to: destination, fileManager: fileManager)
            #expect(fileManager.fileExists(atPath: destination.databaseURL.path))
        }
    }

    @Test func moveContentsRefusesSameAndNestedLocations() throws {
        try withTemporaryDirectory { base in
            let source = try makeSource(in: base)
            #expect(throws: StorageError.sameLocation) {
                try StorageLocation.moveContents(from: source, to: source, fileManager: fileManager)
            }
            let nested = StorageLocation(root: source.root.appending(path: "inner", directoryHint: .isDirectory))
            #expect(throws: StorageError.destinationInsideSource) {
                try StorageLocation.moveContents(from: source, to: nested, fileManager: fileManager)
            }
            #expect(fileManager.fileExists(atPath: source.databaseURL.path))
        }
    }

    @Test func moveContentsLeavesSourceUntouchedWhenDestinationCannotBeCreated() throws {
        try withTemporaryDirectory { base in
            let source = try makeSource(in: base)
            let blocker = base.appending(path: "blocker")
            try Data().write(to: blocker)
            let destination = StorageLocation(root: blocker.appending(path: "root", directoryHint: .isDirectory))
            #expect(throws: (any Error).self) {
                try StorageLocation.moveContents(from: source, to: destination, fileManager: fileManager)
            }
            #expect(fileManager.fileExists(atPath: source.databaseURL.path))
            #expect(fileManager.fileExists(atPath: source.sessionsDirectory.path))
        }
    }

    @Test func moveContentsReportsFailedMove() throws {
        try withTemporaryDirectory { base in
            let source = try makeSource(in: base)
            let destination = StorageLocation(root: base.appending(path: "new", directoryHint: .isDirectory))
            try fileManager.createDirectory(at: destination.root, withIntermediateDirectories: true)
            try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: destination.root.path)
            defer { try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.root.path) }
            do {
                try StorageLocation.moveContents(from: source, to: destination, fileManager: fileManager)
                Issue.record("expected a failure")
            } catch let StorageError.moveFailed(item, alreadyMoved, _) {
                #expect(item == "Lean Memo.sqlite")
                #expect(alreadyMoved.isEmpty)
            }
            #expect(fileManager.fileExists(atPath: source.databaseURL.path))
            #expect(fileManager.fileExists(atPath: source.sessionsDirectory.path))
        }
    }

    @Test func aMoveThatStopsHalfwayPutsEverythingBack() throws {
        try withTemporaryDirectory { base in
            let source = try makeSource(in: base)
            let destination = StorageLocation(root: base.appending(path: "new", directoryHint: .isDirectory))
            let failing = FailingMoveFileManager(failing: ["Sessions"])
            do {
                try StorageLocation.moveContents(from: source, to: destination, fileManager: failing)
                Issue.record("expected a failure")
            } catch let StorageError.moveFailed(item, stranded, _) {
                #expect(item == "Sessions")
                #expect(stranded.isEmpty)
            }
            for suffix in ["", "-wal", "-shm"] {
                #expect(try Data(contentsOf: source.root.appending(path: "Lean Memo.sqlite\(suffix)")) == Data("db\(suffix)".utf8))
            }
            #expect(try Data(contentsOf: source.sessionsDirectory.appending(path: "2026-12/a/audio.m4a")) == Data("audio".utf8))
            #expect(try fileManager.contentsOfDirectory(atPath: destination.root.path).isEmpty)
        }
    }

    @Test func aMoveThatCannotBeUndoneNamesWhatIsLeftBehind() throws {
        try withTemporaryDirectory { base in
            let source = try makeSource(in: base)
            let destination = StorageLocation(root: base.appending(path: "new", directoryHint: .isDirectory))
            let failing = FailingMoveFileManager(failing: ["Sessions"])
            failing.failingRollback = ["Lean Memo.sqlite-shm"]
            do {
                try StorageLocation.moveContents(from: source, to: destination, fileManager: failing)
                Issue.record("expected a failure")
            } catch let StorageError.moveFailed(item, stranded, _) {
                #expect(item == "Sessions")
                #expect(stranded == ["Lean Memo.sqlite-shm"])
            }
            #expect(fileManager.fileExists(atPath: destination.root.appending(path: "Lean Memo.sqlite-shm").path))
        }
    }
}
