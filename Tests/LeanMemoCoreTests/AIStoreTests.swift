// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct AIStoreTests {
    private func withStore(_ body: (SessionStore) async throws -> Void) async throws {
        try await withTemporaryDirectory { root in
            try await body(SessionStore(database: AppDatabase.inMemory(), storage: StorageLocation(root: root)))
        }
    }

    private func create(_ store: SessionStore, title: String = "Call", at offset: TimeInterval = 0) throws -> Int64 {
        let session = try store.createSession(
            kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: date(offset), calendar: utcCalendar)
        return try #require(session.id)
    }

    /// Saves a transcript of segments of 4 s, 10 s apart, so that each is a paragraph of its own, on the given tracks.
    private func save(_ store: SessionStore, _ id: Int64, _ texts: [String], language: String = "en", tracks: [Segment.Track]? = nil) throws {
        let segments = texts.enumerated().map { index, text in
            Segment(
                sessionID: id, track: tracks?[index] ?? .microphone, startMs: index * 10_000, endMs: index * 10_000 + 4_000, text: text,
                language: language)
        }
        try store.saveTranscript(for: id, segments: segments, language: language, model: "m")
    }

    private func notes(_ id: Int64, summary: String = "A summary.", model: String = "gpt-6-luna") -> SessionNotes {
        SessionNotes(
            sessionID: id,
            content: NotesContent(
                summary: summary, decisions: [.init(text: "Ship it.", startMs: 12_000)],
                actionItems: [.init(text: "Send the figures.", owner: "Anna", startMs: nil)], openQuestions: []),
            model: model, endpointHost: "api.openai.com", isLocal: false, createdAt: date(100))
    }

    // MARK: Migration

    @Test func aDatabaseAtVersionFourMigratesToNotesAndExclusion() async throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try AppDatabase.migrator.migrate(queue, upTo: "v4")
        try await queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath, transcriptStatus)
                    VALUES ('meeting', 'Old', '2026-12-08 14:00:00.000', 'done', 'Sessions/old', 'done')
                    """)
        }
        let database = try AppDatabase(writer: queue)
        try withTemporaryDirectory { root in
            let store = SessionStore(database: database, storage: StorageLocation(root: root))
            let old = try #require(try store.session(id: 1))
            #expect(!old.aiExcluded)
            #expect(try store.sessionSummaries().map(\.aiExcluded) == [false])
            #expect(try store.notes(for: 1) == nil)
            try store.saveNotes(notes(1))
            #expect(try store.notes(for: 1) == notes(1))
        }
    }

    // MARK: Notes

    @Test func notesAreSavedLoadedAndReplaced() async throws {
        try await withStore { store in
            let id = try create(store)
            #expect(try store.notes(for: id) == nil)
            try store.saveNotes(notes(id))
            #expect(try store.notes(for: id) == notes(id))
            try store.saveNotes(notes(id, summary: "Newer.", model: "llama"))
            let stored = try #require(try store.notes(for: id))
            #expect(stored.content.summary == "Newer.")
            #expect(stored.model == "llama")
            #expect(stored.source == AISource(model: "llama", host: "api.openai.com", isLocal: false))
            let count = try store.database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM note") }
            #expect(count == 1)
        }
    }

    @Test func notesKeepTheirPointsAndWhereTheyWereWritten() async throws {
        try await withStore { store in
            let id = try create(store)
            try store.saveNotes(
                SessionNotes(
                    sessionID: id, content: notes(id).content, model: "llama3", endpointHost: "localhost", isLocal: true, createdAt: date(5)))
            let stored = try #require(try store.notes(for: id))
            #expect(stored.content.decisions == [.init(text: "Ship it.", startMs: 12_000)])
            #expect(stored.content.actionItems == [.init(text: "Send the figures.", owner: "Anna", startMs: nil)])
            #expect(stored.isLocal)
            #expect(stored.endpointHost == "localhost")
            #expect(stored.createdAt == date(5))
        }
    }

    @Test func savingNotesForAMissingSessionThrows() async throws {
        try await withStore { store in
            #expect(throws: SessionStoreError.sessionNotFound(42)) { try store.saveNotes(notes(42)) }
        }
    }

    @Test func notesCanBeDeleted() async throws {
        try await withStore { store in
            let id = try create(store)
            try store.saveNotes(notes(id))
            try store.deleteNotes(for: id)
            #expect(try store.notes(for: id) == nil)
            try store.deleteNotes(for: id)
        }
    }

    @Test func deletingASessionRemovesItsNotes() async throws {
        try await withStore { store in
            let id = try create(store)
            try store.saveNotes(notes(id))
            try store.deleteSession(id: id)
            let count = try store.database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM note") }
            #expect(count == 0)
        }
    }

    @Test func transcribingAgainLeavesTheNotes() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["one"])
            try store.saveNotes(notes(id))
            try save(store, id, ["one", "two"])
            #expect(try store.notes(for: id) == notes(id))
        }
    }

    @Test func notesAreObserved() async throws {
        try await withStore { store in
            let id = try create(store)
            var values = store.observeNotes(for: id).makeAsyncIterator()
            #expect(try await values.next() == .some(nil))
            try store.saveNotes(notes(id))
            #expect(try await values.next() == .some(notes(id)))
        }
    }

    // MARK: Kept from the AI

    @Test func aMeetingCanBeKeptFromTheAIAndAllowedAgain() async throws {
        try await withStore { store in
            let id = try create(store)
            let other = try create(store, at: 60)
            #expect(try store.session(id: id)?.aiExcluded == false)
            try store.saveNotes(notes(id))
            try store.setAIExcluded(true, for: id)
            #expect(try store.session(id: id)?.aiExcluded == true)
            #expect(try store.session(id: other)?.aiExcluded == false)
            #expect(try store.sessionSummaries().first { $0.id == id }?.aiExcluded == true)
            #expect(try store.notes(for: id) == notes(id))
            try store.setAIExcluded(false, for: id)
            #expect(try store.session(id: id)?.aiExcluded == false)
        }
    }

    // MARK: Retrieval

    @Test func aSearchByAnyTermFindsTheParagraphsThatContainOne() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["We spoke about the budget", "Nothing here", "The roadmap is next"])
            let found = try await store.excerpts(matching: ["budget", "roadmap"])
            #expect(found.map(\.text) == ["We spoke about the budget", "The roadmap is next"])
            #expect(found.map(\.startMs) == [0, 20_000])
            #expect(try await store.excerpts(matching: ["budget"]).count == 1)
            #expect(try await store.excerpts(matching: ["zebra"]).isEmpty)
        }
    }

    @Test func excerptsCarryTheMeetingAndTheSide() async throws {
        try await withStore { store in
            let id = try create(store, title: "Weekly planning", at: 30)
            try save(store, id, ["Hello there", "The budget is fine"], tracks: [.microphone, .system])
            let excerpt = try #require(try await store.excerpts(matching: ["budget"]).first)
            #expect(excerpt == TranscriptExcerpt(
                sessionID: id, title: "Weekly planning", startedAt: date(30), startMs: 10_000, track: .system, text: "The budget is fine"))
        }
    }

    @Test func aStemFindsInflectedFinnishWords() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["Tämä mahtuu budjetissa", "Ei mitään muuta"], language: "fi")
            #expect(try await store.excerpts(matching: ["budjet"]).map(\.text) == ["Tämä mahtuu budjetissa"])
            #expect(try await store.excerpts(matching: ["BUDJETISSA"]).count == 1)
        }
    }

    @Test func termsAreQuotedAndShortOnesAreIgnored() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["She said \"hello\" to everyone", "Plain words"])
            #expect(try await store.excerpts(matching: ["\"hello\""]).count == 1)
            #expect(try await store.excerpts(matching: ["he", "it"]).isEmpty)
            #expect(try await store.excerpts(matching: []).isEmpty)
            #expect(try await store.excerpts(matching: ["he", "plain"]).map(\.text) == ["Plain words"])
        }
    }

    @Test func aMeetingKeptFromTheAIIsNeverFound() async throws {
        try await withStore { store in
            let kept = try create(store, title: "Private")
            let open = try create(store, title: "Open", at: 60)
            try save(store, kept, ["The secret budget"])
            try save(store, open, ["The public budget"])
            try store.setAIExcluded(true, for: kept)
            let found = try await store.excerpts(matching: ["budget"])
            #expect(found.map(\.sessionID) == [open])
            #expect(try store.excerpts(forSession: kept).isEmpty)
            #expect(try store.excerpts(forSession: open).count == 1)
            try store.setAIExcluded(false, for: kept)
            #expect(try await store.excerpts(matching: ["budget"]).count == 2)
        }
    }

    @Test func aHitIsWidenedToItsParagraphAndEachParagraphIsTakenOnce() async throws {
        try await withStore { store in
            let id = try create(store)
            // The first three segments follow each other within the merge gap, so they are one paragraph; the budget is in two of them.
            let segments = [
                Segment(sessionID: id, track: .microphone, startMs: 0, endMs: 3_000, text: "We start with the budget.", language: "en"),
                Segment(sessionID: id, track: .microphone, startMs: 3_500, endMs: 6_000, text: "It is tight.", language: "en"),
                Segment(sessionID: id, track: .microphone, startMs: 6_500, endMs: 9_000, text: "The budget needs a number.", language: "en"),
                Segment(sessionID: id, track: .system, startMs: 9_500, endMs: 12_000, text: "Agreed.", language: "en"),
            ]
            try store.saveTranscript(for: id, segments: segments, language: "en", model: "m")
            let found = try await store.excerpts(matching: ["budget"])
            #expect(found.count == 1)
            #expect(found.first?.text == "We start with the budget. It is tight. The budget needs a number.")
            #expect(found.first?.startMs == 0)
            #expect(found.first?.track == .microphone)
        }
    }

    @Test func excerptsAreOrderedByMeetingDateThenTime() async throws {
        try await withStore { store in
            let later = try create(store, title: "Later", at: 3_600)
            let earlier = try create(store, title: "Earlier", at: 0)
            try save(store, later, ["budget one", "budget budget budget two"])
            try save(store, earlier, ["x", "x", "budget three"])
            let found = try await store.excerpts(matching: ["budget"])
            #expect(found.map(\.title) == ["Earlier", "Later", "Later"])
            #expect(found.map(\.startMs) == [20_000, 0, 10_000])
        }
    }

    @Test func theBestMatchesComeFirstWhenThereIsNotRoomForAll() async throws {
        try await withStore { store in
            let id = try create(store)
            // bm25 favours the shorter text for one occurrence of the term, so "budget" alone is the best match.
            try save(
                store, id, ["budget", "a very long sentence that goes on and on before it finally mentions the budget somewhere near the end"])
            let one = try await store.excerpts(matching: ["budget"], maxSegments: 1)
            #expect(one.map(\.text) == ["budget"])
            #expect(try await store.excerpts(matching: ["budget"], maxSegments: 2).count == 2)
        }
    }

    @Test func excerptsStopAtTheCharacterLimitKeepingTheBestOnes() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["budget", "x", "the budget again with more words", "x", "x", "and a third budget with even more words in it"])
            let all = try await store.excerpts(matching: ["budget"])
            #expect(all.count == 3)
            let limited = try await store.excerpts(matching: ["budget"], maxCharacters: 40)
            #expect(limited.reduce(0) { $0 + $1.text.count } <= 40)
            #expect(limited.count == 2)
            #expect(limited.contains { $0.text == "budget" })
            #expect(try await store.excerpts(matching: ["budget"], maxCharacters: 3).isEmpty)
        }
    }

    @Test func theSegmentLimitIsApplied() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, (0..<10).map { "budget \($0)" })
            #expect(try await store.excerpts(matching: ["budget"], maxSegments: 4).count == 4)
            #expect(try await store.excerpts(matching: ["budget"]).count == 10)
        }
    }

    @Test func theLanguagesOfTheTranscriptsAreListedOnceWithoutKeptMeetings() async throws {
        try await withStore { store in
            let finnish = try create(store)
            let finnishAgain = try create(store, at: 60)
            let english = try create(store, at: 120)
            let kept = try create(store, at: 180)
            _ = try create(store, at: 240)
            try save(store, finnish, ["a"], language: "fi")
            try save(store, finnishAgain, ["a"], language: "fi")
            try save(store, english, ["a"], language: "en")
            try save(store, kept, ["a"], language: "es")
            try store.setAIExcluded(true, for: kept)
            #expect(try store.transcriptLanguages() == ["en", "fi"])
        }
    }
}
