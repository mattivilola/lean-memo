// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
private final class FakePrompts: FolderPrompts {
    var chosen: URL?
    var acceptsCloud = true
    var acceptsExisting = true
    private(set) var asked: [String] = []
    private(set) var failures: [String] = []

    func chooseFolder(startingAt: URL) async -> URL? {
        asked.append("choose")
        return chosen
    }

    func confirmCloudFolder() async -> Bool {
        asked.append("cloud")
        return acceptsCloud
    }

    func confirmExistingLibrary() async -> Bool {
        asked.append("existing")
        return acceptsExisting
    }

    func reportFailure(_ message: String) { failures.append(message) }
}

private struct MoveFailure: Error {}

@MainActor
private final class Harness {
    let base: URL
    let old: URL
    let defaultsName = "LeanMemoTests-\(UUID().uuidString)"
    let settings: AppSettings
    let library: Library
    let prompts = FakePrompts()
    var isIdle = true
    var cloudFolders: Set<String> = []
    private(set) var folderChange: FolderChange!

    init(mover: FolderChange.Mover? = nil) throws {
        base = FileManager.default.temporaryDirectory.appending(path: "LeanMemoTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        old = base.appending(path: "old", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        settings = AppSettings(defaults: defaults)
        library = Library(root: old)
        library.open(at: old)
        let isCloud: (URL) -> Bool = { [unowned self] in self.cloudFolders.contains($0.lastPathComponent) }
        let isIdle: () -> Bool = { [unowned self] in self.isIdle }
        if let mover {
            folderChange = FolderChange(library: library, settings: settings, prompts: prompts, isCaptureIdle: isIdle, settle: {}, isCloudSynced: isCloud, mover: mover)
        } else {
            folderChange = FolderChange(library: library, settings: settings, prompts: prompts, isCaptureIdle: isIdle, settle: {}, isCloudSynced: isCloud)
        }
    }

    func cleanUp() {
        try? library.close()
        try? FileManager.default.removeItem(at: base)
        UserDefaults(suiteName: defaultsName)?.removePersistentDomain(forName: defaultsName)
    }

    func folder(_ name: String) -> URL {
        base.appending(path: name, directoryHint: .isDirectory)
    }

    @discardableResult
    func addSession() throws -> Session {
        let store = try #require(library.store)
        return try store.createSession(kind: .note, appID: nil, appName: nil, title: "Note", startedAt: .now, calendar: .current)
    }

    func titles() throws -> [String] {
        try #require(library.store).allSessions().map(\.title)
    }
}

@MainActor
private func withHarness(mover: FolderChange.Mover? = nil, _ body: (Harness) async throws -> Void) async throws {
    let harness = try Harness(mover: mover)
    defer { harness.cleanUp() }
    try await body(harness)
}

@MainActor
@Suite struct FolderChangeTests {
    @Test func cancellingTheOpenPanelChangesNothing() async throws {
        try await withHarness { h in
            await h.folderChange.run()
            #expect(h.prompts.asked == ["choose"])
            #expect(h.library.storage.root == h.old)
            #expect(h.settings.storageRootPath == nil)
        }
    }

    @Test func theSameFolderDoesNothing() async throws {
        try await withHarness { h in
            try h.addSession()
            h.prompts.chosen = h.old
            await h.folderChange.run()
            #expect(h.prompts.asked == ["choose"])
            #expect(try h.titles() == ["Note"])
            #expect(h.settings.storageRootPath == nil)
        }
    }

    @Test func itIsRefusedWhileCapturing() async throws {
        try await withHarness { h in
            h.isIdle = false
            h.prompts.chosen = h.folder("new")
            await h.folderChange.run()
            #expect(h.prompts.asked.isEmpty)
            #expect(!h.folderChange.canStart)
        }
    }

    @Test func recordingsMoveToANewFolderAndTheLibraryOpensThere() async throws {
        try await withHarness { h in
            let session = try h.addSession()
            let new = h.folder("new")
            h.prompts.chosen = new
            await h.folderChange.run()
            #expect(h.prompts.asked == ["choose"])
            #expect(h.prompts.failures.isEmpty)
            #expect(h.library.storage.root == new)
            #expect(h.settings.storageRootPath == new.path)
            #expect(try h.titles() == ["Note"])
            #expect(FileManager.default.fileExists(atPath: new.appending(path: session.folderPath).path))
            #expect(!FileManager.default.fileExists(atPath: h.old.appending(path: session.folderPath).path))
            #expect(!h.folderChange.isBusy)
        }
    }

    @Test func aCloudFolderNeedsConfirmation() async throws {
        try await withHarness { h in
            h.cloudFolders = ["cloud"]
            h.prompts.chosen = h.folder("cloud")
            h.prompts.acceptsCloud = false
            await h.folderChange.run()
            #expect(h.prompts.asked == ["choose", "cloud"])
            #expect(h.library.storage.root == h.old)
            #expect(h.settings.storageRootPath == nil)

            h.prompts.acceptsCloud = true
            await h.folderChange.run()
            #expect(h.library.storage.root == h.folder("cloud"))
            #expect(h.settings.storageRootPath == h.folder("cloud").path)
        }
    }

    @Test func anExistingLibraryIsUsedAndTheCurrentOneStaysPut() async throws {
        try await withHarness { h in
            let other = h.folder("other")
            let existing = Library(root: other)
            existing.open(at: other)
            _ = try #require(existing.store).createSession(kind: .note, appID: nil, appName: nil, title: "Existing", startedAt: .now, calendar: .current)
            try existing.close()
            let session = try h.addSession()

            h.prompts.chosen = other
            h.prompts.acceptsExisting = false
            await h.folderChange.run()
            #expect(h.prompts.asked == ["choose", "existing"])
            #expect(h.library.storage.root == h.old)

            h.prompts.acceptsExisting = true
            await h.folderChange.run()
            #expect(h.library.storage.root == other)
            #expect(h.settings.storageRootPath == other.path)
            #expect(try h.titles() == ["Existing"])
            #expect(FileManager.default.fileExists(atPath: h.old.appending(path: session.folderPath).path))
            #expect(FileManager.default.fileExists(atPath: h.old.appending(path: "Lean Memo.sqlite").path))
        }
    }

    @Test func aFailedMoveReopensTheOldLibraryWithNothingLost() async throws {
        try await withHarness(mover: { _, _ in throw MoveFailure() }) { h in
            let session = try h.addSession()
            h.prompts.chosen = h.folder("new")
            await h.folderChange.run()
            #expect(h.prompts.failures.count == 1)
            #expect(h.library.storage.root == h.old)
            #expect(h.settings.storageRootPath == nil)
            #expect(try h.titles() == ["Note"])
            #expect(FileManager.default.fileExists(atPath: h.old.appending(path: session.folderPath).path))
            #expect(!h.folderChange.isBusy)
            #expect(!h.folderChange.isMoving)
        }
    }

    @Test func choosingAFolderRecoversFromAnUnavailableStorageRoot() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        try h.library.close()
        try FileManager.default.removeItem(at: h.old)
        let blocker = h.folder("blocker")
        try Data().write(to: blocker)
        h.library.open(at: blocker.appending(path: "root", directoryHint: .isDirectory))
        #expect(h.library.store == nil)
        let new = h.folder("fresh")
        h.prompts.chosen = new
        await h.folderChange.run()
        #expect(h.prompts.failures.isEmpty)
        #expect(h.library.store != nil)
        #expect(h.library.storage.root == new)
        #expect(h.settings.storageRootPath == new.path)
    }

    @Test func errorMessagesAreReadable() {
        #expect(FolderChange.message(for: StorageError.destinationNotEmpty) == L10n.string("folder.error.notEmpty"))
        let stranded = FolderChange.message(for: StorageError.moveFailed(item: "Sessions", alreadyMoved: ["Lean Memo.sqlite"], reason: "disk full"))
        #expect(stranded.contains("Sessions"))
        #expect(stranded.contains("disk full"))
        #expect(stranded.contains("Lean Memo.sqlite"))
    }
}
