// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct SessionStoreTests {
    private let fileManager = FileManager.default

    private func withStore(_ body: (SessionStore, StorageLocation) throws -> Void) throws {
        try withTemporaryDirectory { root in
            let location = StorageLocation(root: root)
            try body(SessionStore(database: AppDatabase.inMemory(), storage: location), location)
        }
    }

    private func create(_ store: SessionStore, title: String = "Zoom", at offset: TimeInterval = 0, kind: Session.Kind = .meeting) throws -> Session {
        try store.createSession(
            kind: kind, appID: kind == .meeting ? "zoom" : nil, appName: kind == .meeting ? "Zoom" : nil,
            title: title, startedAt: date(offset), calendar: utcCalendar
        )
    }

    @Test func createSessionCreatesFolderAndRow() throws {
        try withStore { store, location in
            let session = try create(store)
            let id = try #require(session.id)
            #expect(session.status == .recording)
            #expect(session.folderPath == "Sessions/2026-12/2026-12-08 14.00 Zoom")
            #expect(fileManager.fileExists(atPath: location.url(forRelativePath: session.folderPath).path))
            #expect(try store.session(id: id) == session)
            #expect(session.audioFile == nil)
            #expect(!session.consentLineCopied)
        }
    }

    @Test func lifecycle() throws {
        try withStore { store, _ in
            let session = try create(store)
            let id = try #require(session.id)
            try store.setAudioFile("audio.m4a", for: id)
            try store.renameSession(id: id, title: "Weekly sync")
            try store.setConsentLineCopied(id: id)
            try store.finishSession(id: id, endedAt: date(600))
            let stored = try #require(try store.session(id: id))
            #expect(stored.audioFile == "audio.m4a")
            #expect(stored.title == "Weekly sync")
            #expect(stored.folderPath == session.folderPath)
            #expect(stored.consentLineCopied)
            #expect(stored.status == .done)
            #expect(stored.endedAt == date(600))
        }
    }

    @Test func finishingUnknownSessionThrows() throws {
        try withStore { store, _ in
            #expect(throws: SessionStoreError.sessionNotFound(42)) { try store.finishSession(id: 42, endedAt: date()) }
        }
    }

    @Test func finishClosesOpenMarkers() throws {
        try withStore { store, _ in
            let id = try #require(try create(store).id)
            try store.openMarker(sessionID: id, kind: .pause, startMs: 1000)
            try store.closeMarker(sessionID: id, kind: .pause, endMs: 2000)
            try store.openMarker(sessionID: id, kind: .mute, startMs: 3000)
            try store.finishSession(id: id, endedAt: date(10))
            let markers = try store.markers(for: id)
            #expect(markers.map(\.startMs) == [1000, 3000])
            #expect(markers.map(\.endMs) == [2000, 10_000])
        }
    }

    @Test func closeMarkerOnlyTouchesMatchingOpenMarker() throws {
        try withStore { store, _ in
            let id = try #require(try create(store).id)
            try store.openMarker(sessionID: id, kind: .pause, startMs: 100)
            try store.openMarker(sessionID: id, kind: .mute, startMs: 200)
            try store.closeMarker(sessionID: id, kind: .mute, endMs: 300)
            try store.closeMarker(sessionID: id, kind: .mute, endMs: 400)
            #expect(try store.markers(for: id).map(\.endMs) == [nil, 300])
        }
    }

    @Test func crashRecoveryMarksRecordingSessionsInterrupted() throws {
        try withStore { store, _ in
            let crashed = try create(store, title: "A")
            try store.openMarker(sessionID: try #require(crashed.id), kind: .pause, startMs: 500)
            let finished = try create(store, title: "B", at: 100)
            try store.finishSession(id: try #require(finished.id), endedAt: date(200))
            let interrupted = try store.markInterruptedSessions(endedAt: date(1000))
            #expect(interrupted.map(\.id) == [crashed.id])
            #expect(interrupted.first?.status == .interrupted)
            #expect(interrupted.first?.endedAt == date(1000))
            #expect(try store.markers(for: try #require(crashed.id)).map(\.endMs) == [1_000_000])
            #expect(try store.session(id: try #require(finished.id))?.status == .done)
            #expect(try store.markInterruptedSessions(endedAt: date(2000)).isEmpty)
        }
    }

    @Test func markInterruptedClosesOpenMarkers() throws {
        try withStore { store, _ in
            let session = try create(store)
            let id = try #require(session.id)
            try store.openMarker(sessionID: id, kind: .mute, startMs: 1_000)
            try store.markInterrupted(id: id, endedAt: date(30))
            let stored = try #require(try store.session(id: id))
            #expect(stored.status == .interrupted)
            #expect(stored.endedAt == date(30))
            #expect(try store.markers(for: id).map(\.endMs) == [30_000])
            #expect(throws: SessionStoreError.sessionNotFound(42)) { try store.markInterrupted(id: 42, endedAt: date()) }
        }
    }

    @Test func deleteRemovesFolderAndRowAndCascadesMarkers() throws {
        try withStore { store, location in
            let session = try create(store)
            let id = try #require(session.id)
            let folder = location.url(forRelativePath: session.folderPath)
            try Data("x".utf8).write(to: folder.appending(path: "audio.m4a"))
            try store.openMarker(sessionID: id, kind: .pause, startMs: 0)
            try store.deleteSession(id: id)
            #expect(!fileManager.fileExists(atPath: folder.path))
            #expect(try store.session(id: id) == nil)
            #expect(try store.markers(for: id).isEmpty)
        }
    }

    @Test func deleteWithMissingFolderSucceeds() throws {
        try withStore { store, location in
            let session = try create(store)
            let id = try #require(session.id)
            try fileManager.removeItem(at: location.url(forRelativePath: session.folderPath))
            try store.deleteSession(id: id)
            #expect(try store.session(id: id) == nil)
            try store.deleteSession(id: id)
        }
    }

    @Test func removeAudioDeletesFileAndClearsColumn() throws {
        try withStore { store, location in
            let session = try create(store)
            let id = try #require(session.id)
            let file = location.url(forRelativePath: session.folderPath).appending(path: "audio.m4a")
            try Data("x".utf8).write(to: file)
            try store.setAudioFile("audio.m4a", for: id)
            try store.removeAudio(for: id)
            #expect(!fileManager.fileExists(atPath: file.path))
            #expect(try store.session(id: id)?.audioFile == nil)
            #expect(fileManager.fileExists(atPath: location.url(forRelativePath: session.folderPath).path))
            try store.removeAudio(for: id)
        }
    }

    @Test func removeAudioWithMissingFileClearsColumn() throws {
        try withStore { store, _ in
            let id = try #require(try create(store).id)
            try store.setAudioFile("gone.m4a", for: id)
            try store.removeAudio(for: id)
            #expect(try store.session(id: id)?.audioFile == nil)
        }
    }

    @Test func removeAudioStopsWaitingForATranscriptButKeepsAFinishedOne() throws {
        try withStore { store, _ in
            for (status, expected) in [(Session.TranscriptStatus.pending, Session.TranscriptStatus.none), (.failed, .none), (.done, .done)] {
                let id = try #require(try create(store).id)
                try store.setAudioFile("gone.m4a", for: id)
                try store.setTranscriptStatus(status, for: id)
                try store.removeAudio(for: id)
                #expect(try store.session(id: id)?.transcriptStatus == expected)
            }
        }
    }

    @Test func dayQueryBoundaries() throws {
        try withStore { store, _ in
            let midnight = utcCalendar.startOfDay(for: date())
            let before = try create(store, title: "before", at: midnight.timeIntervalSince(date()) - 1)
            let first = try create(store, title: "first", at: midnight.timeIntervalSince(date()))
            let noon = try create(store, title: "noon", at: 0)
            let last = try create(store, title: "last", at: midnight.timeIntervalSince(date()) + 86_399)
            let next = try create(store, title: "next", at: midnight.timeIntervalSince(date()) + 86_400)
            let day = try store.sessions(onDayContaining: date(), calendar: utcCalendar)
            #expect(day.map(\.id) == [last.id, noon.id, first.id])
            #expect(try store.allSessions().map(\.id) == [next.id, last.id, noon.id, first.id, before.id])
        }
    }

    @Test func dayQueryRespectsCalendarTimeZone() throws {
        try withStore { store, _ in
            var helsinki = utcCalendar
            helsinki.timeZone = TimeZone(identifier: "Europe/Helsinki") ?? .gmt
            // 2026-12-08 22:30 UTC is already 2026-12-09 00:30 in Helsinki.
            let lateEvening = try create(store, title: "late", at: 8.5 * 3600)
            #expect(try store.sessions(onDayContaining: date(), calendar: utcCalendar).map(\.id) == [lateEvening.id])
            #expect(try store.sessions(onDayContaining: date(), calendar: helsinki).isEmpty)
            #expect(try store.sessions(onDayContaining: date(24 * 3600), calendar: helsinki).map(\.id) == [lateEvening.id])
        }
    }

    @Test func exclusions() throws {
        try withStore { store, _ in
            #expect(try store.excludedAppIDs().isEmpty)
            try store.addAppExclusion("slack")
            try store.addAppExclusion("slack")
            try store.addAppExclusion("arc")
            #expect(try store.excludedAppIDs() == ["slack", "arc"])
            try store.removeAppExclusion("slack")
            try store.removeAppExclusion("slack")
            #expect(try store.excludedAppIDs() == ["arc"])
        }
    }

    @Test func observationEmitsOnChange() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        var iterator = store.observeSessions(onDayContaining: date(), calendar: utcCalendar).makeAsyncIterator()
        #expect(try await iterator.next() == [])
        let session = try create(store)
        #expect(try await iterator.next()?.map(\.id) == [session.id])
        try store.renameSession(id: try #require(session.id), title: "Renamed")
        #expect(try await iterator.next()?.first?.title == "Renamed")
    }

    @Test func databaseFileReopensWithData() throws {
        try withTemporaryDirectory { root in
            let location = StorageLocation(root: root)
            var created: Session?
            do {
                let store = SessionStore(database: try AppDatabase(url: location.databaseURL), storage: location)
                created = try create(store)
            }
            let reopened = SessionStore(database: try AppDatabase(url: location.databaseURL), storage: location)
            #expect(try reopened.allSessions() == [try #require(created)])
        }
    }
}
