// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct SessionSummaryTests {
    private func withStore(_ body: (SessionStore) async throws -> Void) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(SessionStore(database: AppDatabase.inMemory(), storage: StorageLocation(root: root)))
    }

    private func create(_ store: SessionStore, title: String, at offset: TimeInterval, audio: Bool = true, finished: Bool = true) throws -> Int64 {
        let session = try store.createSession(
            kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: date(offset), calendar: utcCalendar)
        let id = try #require(session.id)
        if audio { try store.setAudioFile("audio.m4a", for: id) }
        if finished { try store.finishSession(id: id, endedAt: date(offset + 60)) }
        return id
    }

    @Test func summariesAreNewestFirstAndCarryTheListFields() async throws {
        try await withStore { store in
            let old = try create(store, title: "Old", at: 0)
            let noAudio = try create(store, title: "Muted", at: 100, audio: false)
            let live = try create(store, title: "Live", at: 200, finished: false)
            var iterator = store.observeSessions().makeAsyncIterator()
            let rows = try #require(try await iterator.next())
            #expect(rows.map(\.id) == [live, noAudio, old])
            #expect(rows.map(\.title) == ["Live", "Muted", "Old"])
            #expect(rows.map(\.hasAudio) == [true, false, true])
            #expect(rows.map(\.status) == [.recording, .done, .done])
            #expect(rows.map(\.duration) == [nil, 60, 60])
            #expect(rows[0].appName == "Zoom")
            #expect(rows[0].kind == .meeting)
            #expect(rows[2].transcriptStatus == .pending)
            #expect(rows[1].transcriptStatus == Session.TranscriptStatus.none)
        }
    }

    @Test func observationDeliversChanges() async throws {
        try await withStore { store in
            let id = try create(store, title: "Before", at: 0)
            var iterator = store.observeSessions().makeAsyncIterator()
            #expect(try await iterator.next()?.first?.title == "Before")
            try store.renameSession(id: id, title: "After")
            #expect(try await iterator.next()?.first?.title == "After")
            try store.deleteSession(id: id)
            #expect(try await iterator.next()?.isEmpty == true)
        }
    }

    @Test func requestTranscriptionQueuesOnlyFinishedSessionsWithAudio() async throws {
        try await withStore { store in
            let done = try create(store, title: "Done", at: 0)
            try store.setTranscriptStatus(.failed, for: done)
            let noAudio = try create(store, title: "No audio", at: 100, audio: false)
            let live = try create(store, title: "Live", at: 200, finished: false)
            for id in [done, noAudio, live] { try store.requestTranscription(for: id) }
            #expect(try store.session(id: done)?.transcriptStatus == .pending)
            #expect(try store.session(id: noAudio)?.transcriptStatus == Session.TranscriptStatus.none)
            #expect(try store.session(id: live)?.transcriptStatus == Session.TranscriptStatus.none)
            #expect(try store.sessionsAwaitingTranscription().map(\.id) == [done])
        }
    }
}
