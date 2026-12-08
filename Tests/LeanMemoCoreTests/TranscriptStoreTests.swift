// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct TranscriptStoreTests {
    private func withStore(_ body: (SessionStore) throws -> Void) throws {
        try withTemporaryDirectory { root in
            try body(SessionStore(database: AppDatabase.inMemory(), storage: StorageLocation(root: root)))
        }
    }

    private func create(_ store: SessionStore, title: String = "Zoom", at offset: TimeInterval = 0, audio: String? = "audio.m4a") throws -> Int64 {
        let session = try store.createSession(
            kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: date(offset), calendar: utcCalendar
        )
        let id = try #require(session.id)
        if let audio { try store.setAudioFile(audio, for: id) }
        return id
    }

    private func segmentCount(_ database: AppDatabase) throws -> Int {
        try database.writer.read { db in try Segment.fetchCount(db) }
    }

    private func status(_ store: SessionStore, _ id: Int64) throws -> Session.TranscriptStatus {
        try #require(try store.session(id: id)).transcriptStatus
    }

    private func segment(_ track: Segment.Track, _ startMs: Int, _ endMs: Int, _ text: String, language: String? = "fi") -> Segment {
        Segment(sessionID: 0, track: track, startMs: startMs, endMs: endMs, text: text, language: language)
    }

    @Test func migrationFromV1KeepsDataAndAddsDefaults() throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try AppDatabase.migrator.migrate(queue, upTo: "v1")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath, audioFile)
                    VALUES ('meeting', 'Old', '2026-12-08 14:00:00.000', 'done', 'Sessions/old', 'audio.m4a')
                    """
            )
        }
        let database = try AppDatabase(writer: queue)
        let sessions = try database.writer.read { db in try Session.fetchAll(db) }
        #expect(sessions.count == 1)
        #expect(sessions.first?.title == "Old")
        #expect(sessions.first?.transcriptStatus == Session.TranscriptStatus.none)
        #expect(sessions.first?.transcriptLanguage == nil)
        #expect(sessions.first?.transcriptModel == nil)
        #expect(try segmentCount(database) == 0)
    }

    @Test func finishAndInterruptQueueTranscriptionOnlyWithAudio() throws {
        try withStore { store in
            let withAudio = try create(store, title: "A")
            let withoutAudio = try create(store, title: "B", at: 10, audio: nil)
            try store.finishSession(id: withAudio, endedAt: date(60))
            try store.finishSession(id: withoutAudio, endedAt: date(70))
            #expect(try status(store, withAudio) == .pending)
            #expect(try status(store, withoutAudio) == Session.TranscriptStatus.none)

            let single = try create(store, title: "C", at: 100)
            try store.markInterrupted(id: single, endedAt: date(160))
            #expect(try status(store, single) == .pending)

            let crashedWithAudio = try create(store, title: "D", at: 200)
            let crashedWithoutAudio = try create(store, title: "E", at: 210, audio: nil)
            _ = try store.markInterruptedSessions(endedAt: date(300))
            #expect(try status(store, crashedWithAudio) == .pending)
            #expect(try status(store, crashedWithoutAudio) == Session.TranscriptStatus.none)
        }
    }

    @Test func setTranscriptStatus() throws {
        try withStore { store in
            let id = try create(store)
            try store.setTranscriptStatus(.running, for: id)
            #expect(try status(store, id) == .running)
            try store.setTranscriptStatus(.failed, for: id)
            #expect(try status(store, id) == .failed)
        }
    }

    @Test func saveTranscriptReplacesSegmentsAndMarksDone() throws {
        try withStore { store in
            let id = try create(store)
            let other = try create(store, title: "Other", at: 10)
            try store.finishSession(id: id, endedAt: date(60))
            try store.saveTranscript(
                for: id, segments: [segment(.system, 2000, 3000, "second"), segment(.microphone, 0, 1500, "first")],
                language: "fi", model: "large-v3-turbo"
            )
            try store.saveTranscript(for: other, segments: [segment(.system, 0, 100, "other")], language: nil, model: "m")
            #expect(try store.segments(for: id).map(\.text) == ["first", "second"])
            #expect(try store.segments(for: id).map(\.track) == [.microphone, .system])
            #expect(try store.segments(for: id).allSatisfy { $0.sessionID == id })
            let stored = try #require(try store.session(id: id))
            #expect(stored.transcriptStatus == .done)
            #expect(stored.transcriptLanguage == "fi")
            #expect(stored.transcriptModel == "large-v3-turbo")

            try store.saveTranscript(for: id, segments: [segment(.system, 5, 10, "again", language: nil)], language: "en", model: "m2")
            #expect(try store.segments(for: id).map(\.text) == ["again"])
            #expect(try store.segments(for: id).first?.language == nil)
            #expect(try store.session(id: id)?.transcriptLanguage == "en")
            #expect(try store.segments(for: other).map(\.text) == ["other"])
        }
    }

    @Test func saveTranscriptForUnknownSessionThrowsAndWritesNothing() throws {
        try withStore { store in
            #expect(throws: SessionStoreError.sessionNotFound(42)) {
                try store.saveTranscript(for: 42, segments: [segment(.system, 0, 1, "x")], language: nil, model: "m")
            }
            let count = try segmentCount(store.database)
            #expect(count == 0)
        }
    }

    @Test func segmentsAreOrderedByStartThenInsertion() throws {
        try withStore { store in
            let id = try create(store)
            try store.saveTranscript(
                for: id,
                segments: [segment(.system, 500, 900, "c"), segment(.system, 100, 200, "a"), segment(.microphone, 100, 300, "b")],
                language: nil, model: "m"
            )
            #expect(try store.segments(for: id).map(\.text) == ["a", "b", "c"])
        }
    }

    @Test func awaitingTranscriptionListsPendingAndRunningOldestFirst() throws {
        try withStore { store in
            let newest = try create(store, title: "newest", at: 300)
            let oldest = try create(store, title: "oldest", at: 0)
            let middle = try create(store, title: "middle", at: 100)
            let doneAlready = try create(store, title: "done", at: 50)
            let failed = try create(store, title: "failed", at: 60)
            let noAudio = try create(store, title: "noaudio", at: 70, audio: nil)
            let recording = try create(store, title: "recording", at: 400)
            for id in [newest, oldest, middle, doneAlready, failed, noAudio] {
                try store.finishSession(id: id, endedAt: date(1000))
            }
            try store.setTranscriptStatus(.running, for: middle)
            try store.saveTranscript(for: doneAlready, segments: [], language: nil, model: "m")
            try store.setTranscriptStatus(.failed, for: failed)
            try store.setTranscriptStatus(.pending, for: noAudio)
            try store.setTranscriptStatus(.pending, for: recording)
            #expect(try store.sessionsAwaitingTranscription().compactMap(\.id) == [oldest, middle, newest])
            try store.removeAudio(for: oldest)
            #expect(try store.sessionsAwaitingTranscription().compactMap(\.id) == [middle, newest])
        }
    }

    @Test func deletingSessionDeletesItsSegmentsButRemovingAudioKeepsThem() throws {
        try withStore { store in
            let id = try create(store)
            let other = try create(store, title: "Other", at: 10)
            try store.saveTranscript(for: id, segments: [segment(.system, 0, 100, "gone")], language: nil, model: "m")
            try store.saveTranscript(for: other, segments: [segment(.system, 0, 100, "stays")], language: nil, model: "m")
            try store.removeAudio(for: id)
            #expect(try store.segments(for: id).map(\.text) == ["gone"])
            try store.deleteSession(id: id)
            #expect(try store.segments(for: id).isEmpty)
            #expect(try store.segments(for: other).map(\.text) == ["stays"])
            #expect(try segmentCount(store.database) == 1)
        }
    }

    @Test func observationEmitsWhenTranscriptIsSaved() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        let id = try create(store)
        var iterator = store.observeSegments(for: id).makeAsyncIterator()
        #expect(try await iterator.next() == [])
        try store.saveTranscript(for: id, segments: [segment(.system, 0, 100, "hello")], language: "en", model: "m")
        #expect(try await iterator.next()?.map(\.text) == ["hello"])
    }
}
