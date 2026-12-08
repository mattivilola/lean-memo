// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct CleanUpTests {
    private let fileManager = FileManager.default
    private let day: TimeInterval = 86_400
    private let now = date()

    private func withStore(_ body: (SessionStore, StorageLocation) throws -> Void) throws {
        try withTemporaryDirectory { root in
            let location = StorageLocation(root: root)
            try body(SessionStore(database: AppDatabase.inMemory(), storage: location), location)
        }
    }

    /// A finished recording that ended `daysAgo` days before `now`, with audio and, when asked, two screenshots and a notes file.
    @discardableResult
    private func recording(
        _ store: SessionStore, _ location: StorageLocation, daysAgo: Double, title: String = "Zoom", screenshots: Bool = false,
        status: Session.Status = .done
    ) throws -> Session {
        let ended = now.addingTimeInterval(-daysAgo * day)
        var session = try store.createSession(
            kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: ended.addingTimeInterval(-1_800), calendar: utcCalendar)
        let id = try #require(session.id)
        let folder = location.url(forRelativePath: session.folderPath)
        try Data(repeating: 1, count: 30_000).write(to: folder.appending(path: "audio.m4a"))
        try Data(repeating: 2, count: 100).write(to: folder.appending(path: "notes.md"))
        try store.setAudioFile("audio.m4a", for: id)
        if screenshots {
            try Data(repeating: 3, count: 9_000).write(to: folder.appending(path: "shot.heic"))
            try fileManager.createDirectory(at: folder.appending(path: "screens"), withIntermediateDirectories: true)
            try Data(repeating: 4, count: 9_000).write(to: folder.appending(path: "screens/one.PNG"))
        }
        switch status {
        case .done: try store.finishSession(id: id, endedAt: ended)
        case .interrupted: try store.markInterrupted(id: id, endedAt: ended)
        case .recording: break
        }
        session = try #require(try store.session(id: id))
        return session
    }

    private func exists(_ location: StorageLocation, _ session: Session, _ file: String = "") -> Bool {
        fileManager.fileExists(atPath: location.url(forRelativePath: session.folderPath).appending(path: file).path)
    }

    private func size(_ location: StorageLocation, _ session: Session, _ file: String) -> Int64 {
        StorageUsage.allocatedBytes(ofFileAt: location.url(forRelativePath: session.folderPath).appending(path: file))
    }

    // MARK: Age

    @Test func ageCutoffs() {
        #expect(CleanUp.Age.allCases == [.days7, .days30, .days90, .year, .all])
        #expect(CleanUp.Age.days7.cutoff(now: now) == now.addingTimeInterval(-7 * day))
        #expect(CleanUp.Age.days30.cutoff(now: now) == now.addingTimeInterval(-30 * day))
        #expect(CleanUp.Age.days90.cutoff(now: now) == now.addingTimeInterval(-90 * day))
        #expect(CleanUp.Age.year.cutoff(now: now) == now.addingTimeInterval(-365 * day))
        #expect(CleanUp.Age.all.cutoff(now: now) == nil)
    }

    // MARK: Candidates

    @Test func candidatesAreFinishedOrInterruptedOlderRecordingsOldestFirst() throws {
        try withStore { store, location in
            let newest = try recording(store, location, daysAgo: 8)
            let oldest = try recording(store, location, daysAgo: 100, status: .interrupted)
            let middle = try recording(store, location, daysAgo: 40)
            try recording(store, location, daysAgo: 2)
            let live = try recording(store, location, daysAgo: 500, status: .recording)
            #expect(try store.candidates(olderThan: .days7, now: now).map(\.id) == [oldest.id, middle.id, newest.id])
            #expect(try store.candidates(olderThan: .days30, now: now).map(\.id) == [oldest.id, middle.id])
            #expect(try store.candidates(olderThan: .days90, now: now).map(\.id) == [oldest.id])
            #expect(try store.candidates(olderThan: .year, now: now).isEmpty)
            let all = try store.candidates(olderThan: .all, now: now)
            #expect(all.count == 4)
            #expect(!all.contains { $0.id == live.id })
        }
    }

    @Test func aRecordingEndingExactlyAtTheCutoffIsNotOlder() throws {
        try withStore { store, location in
            let boundary = try recording(store, location, daysAgo: 30)
            #expect(try store.candidates(olderThan: .days30, now: now).isEmpty)
            #expect(try store.candidates(olderThan: .days30, now: now.addingTimeInterval(1)).map(\.id) == [boundary.id])
        }
    }

    @Test func aRecordingWithoutAnEndCountsFromItsStart() throws {
        try withStore { store, location in
            let session = try recording(store, location, daysAgo: 40)
            let id = try #require(session.id)
            try store.database.writer.write { db in try db.execute(sql: "UPDATE session SET endedAt = NULL WHERE id = ?", arguments: [id]) }
            #expect(try store.candidates(olderThan: .days30, now: now).map(\.id) == [session.id])
            // The start was 30 minutes before the end, so it is still older than 40 days.
            #expect(try store.candidates(olderThan: .days90, now: now).isEmpty)
        }
    }

    // MARK: Preview

    @Test func previewSumsAudioAndScreenshotsOfTheCandidates() throws {
        try withStore { store, location in
            let first = try recording(store, location, daysAgo: 40, screenshots: true)
            let second = try recording(store, location, daysAgo: 50)
            try recording(store, location, daysAgo: 1, screenshots: true)
            let preview = try CleanUp(store: store, olderThan: .days30, now: now).preview()
            #expect(preview.count == 2)
            #expect(preview.audioBytes == size(location, first, "audio.m4a") + size(location, second, "audio.m4a"))
            #expect(preview.screenshotBytes == size(location, first, "shot.heic") + size(location, first, "screens/one.PNG"))
            #expect(preview.audioBytes >= 60_000)
            #expect(preview.screenshotBytes >= 18_000)
        }
    }

    @Test func previewOfNothingIsZero() throws {
        try withStore { store, location in
            try recording(store, location, daysAgo: 1)
            let preview = try CleanUp(store: store, olderThan: .days30, now: now).preview()
            #expect(preview == CleanUp.Preview(count: 0, audioBytes: 0, screenshotBytes: 0))
        }
    }

    // MARK: Files only

    @Test func filesOnlyRemovesAudioAndScreenshotsAndKeepsTheRest() throws {
        try withStore { store, location in
            let old = try recording(store, location, daysAgo: 40, screenshots: true)
            let recent = try recording(store, location, daysAgo: 1, screenshots: true)
            let expectedFreed = size(location, old, "audio.m4a") + size(location, old, "shot.heic") + size(location, old, "screens/one.PNG")
            let id = try #require(old.id)
            try store.openMarker(sessionID: id, kind: .pause, startMs: 10)
            let outcome = try CleanUp(store: store, olderThan: .days30, now: now).run(scope: .filesOnly)
            #expect(outcome == CleanUp.Outcome(cleaned: 1, failed: 0, freedBytes: expectedFreed))
            #expect(!exists(location, old, "audio.m4a"))
            #expect(!exists(location, old, "shot.heic"))
            #expect(!exists(location, old, "screens/one.PNG"))
            #expect(exists(location, old, "notes.md"))
            let row = try #require(try store.session(id: id))
            #expect(row.audioFile == nil)
            #expect(row.title == old.title)
            #expect(try store.markers(for: id).count == 1)
            #expect(exists(location, recent, "audio.m4a"))
            #expect(exists(location, recent, "shot.heic"))
            #expect(try store.session(id: try #require(recent.id))?.audioFile == "audio.m4a")
        }
    }

    @Test func aMissingFileIsNotAFailure() throws {
        try withStore { store, location in
            let session = try recording(store, location, daysAgo: 40)
            try fileManager.removeItem(at: location.url(forRelativePath: session.folderPath).appending(path: "audio.m4a"))
            let outcome = try CleanUp(store: store, olderThan: .days30, now: now).run(scope: .filesOnly)
            #expect(outcome == CleanUp.Outcome(cleaned: 1, failed: 0, freedBytes: 0))
            #expect(try store.session(id: try #require(session.id))?.audioFile == nil)
        }
    }

    @Test func aMissingFolderIsNotAFailure() throws {
        try withStore { store, location in
            let session = try recording(store, location, daysAgo: 40)
            try fileManager.removeItem(at: location.url(forRelativePath: session.folderPath))
            for scope in [CleanUp.Scope.filesOnly, .everything] {
                let outcome = try CleanUp(store: store, olderThan: .days30, now: now).run(scope: scope)
                #expect(outcome.failed == 0)
            }
        }
    }

    // MARK: Everything

    @Test func everythingRemovesRowsMarkersAndFolders() throws {
        try withStore { store, location in
            let old = try recording(store, location, daysAgo: 40, screenshots: true)
            let recent = try recording(store, location, daysAgo: 1)
            let id = try #require(old.id)
            try store.openMarker(sessionID: id, kind: .mute, startMs: 5)
            let folderBytes = ["audio.m4a", "notes.md", "shot.heic", "screens/one.PNG"].map { size(location, old, $0) }.reduce(0, +)
            let outcome = try CleanUp(store: store, olderThan: .days30, now: now).run(scope: .everything)
            #expect(outcome == CleanUp.Outcome(cleaned: 1, failed: 0, freedBytes: folderBytes))
            #expect(try store.session(id: id) == nil)
            #expect(try store.markers(for: id).isEmpty)
            #expect(!exists(location, old))
            #expect(try store.session(id: try #require(recent.id)) != nil)
            #expect(exists(location, recent, "audio.m4a"))
        }
    }

    @Test func everythingWorksOnAnOnDiskDatabase() throws {
        try withTemporaryDirectory { root in
            let location = StorageLocation(root: root)
            let store = SessionStore(database: try AppDatabase(url: location.databaseURL), storage: location)
            try recording(store, location, daysAgo: 40)
            let outcome = try CleanUp(store: store, olderThan: .all, now: now).run(scope: .everything)
            #expect(outcome.cleaned == 1)
            #expect(outcome.failed == 0)
            #expect(try store.allSessions().isEmpty)
        }
    }

    // MARK: Safety

    @Test func aRecordingInProgressIsNeverTouched() throws {
        try withStore { store, location in
            let live = try recording(store, location, daysAgo: 500, status: .recording)
            let cleanUp = try CleanUp(store: store, olderThan: .all, now: now)
            #expect(cleanUp.candidates.isEmpty)
            #expect(cleanUp.run(scope: .everything) == CleanUp.Outcome())
            #expect(try store.session(id: try #require(live.id)) != nil)
            #expect(exists(location, live, "audio.m4a"))
        }
    }

    @Test func failuresAreCountedAndTheRunContinues() throws {
        try withStore { store, location in
            let blocked = try recording(store, location, daysAgo: 90)
            let fine = try recording(store, location, daysAgo: 40, title: "Teams")
            let blockedFolder = location.url(forRelativePath: blocked.folderPath)
            // Files cannot be removed from a folder that is not writable.
            try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: blockedFolder.path)
            defer { try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: blockedFolder.path) }
            let freeable = size(location, fine, "audio.m4a")
            let outcome = try CleanUp(store: store, olderThan: .days30, now: now).run(scope: .filesOnly)
            #expect(outcome == CleanUp.Outcome(cleaned: 1, failed: 1, freedBytes: freeable))
            #expect(!exists(location, fine, "audio.m4a"))
            #expect(exists(location, blocked, "audio.m4a"))
            #expect(try store.session(id: try #require(blocked.id))?.audioFile == "audio.m4a")
        }
    }
}
