// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct TranscriptSearchTests {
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

    private func save(_ store: SessionStore, _ id: Int64, _ texts: [String]) throws {
        let segments = texts.enumerated().map { index, text in
            Segment(sessionID: id, track: .microphone, startMs: index * 5_000, endMs: index * 5_000 + 4_000, text: text, language: "en")
        }
        try store.saveTranscript(for: id, segments: segments, language: "en", model: "m")
    }

    private func search(_ store: SessionStore, _ text: String) async throws -> [Int64: TranscriptMatch] {
        try await store.searchTranscripts(SearchQuery(text))
    }

    private func checkIntegrity(_ database: AppDatabase) throws {
        try database.writer.write { db in
            #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
            // With rank 1 the check also compares the index with the `segment` table.
            try db.execute(sql: "INSERT INTO segment_fts(segment_fts, rank) VALUES('integrity-check', 1)")
        }
    }

    @Test func aDatabaseAtVersionThreeMigratesAndIsSearchable() async throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try AppDatabase.migrator.migrate(queue, upTo: "v3")
        try await queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath, transcriptStatus)
                    VALUES ('meeting', 'Old', '2026-12-08 14:00:00.000', 'done', 'Sessions/old', 'done')
                    """)
            try db.execute(
                sql: """
                    INSERT INTO segment (sessionID, track, startMs, endMs, text) VALUES
                    (1, 'microphone', 0, 4000, 'Puhuimme budjetista eilen'),
                    (1, 'system', 5000, 9000, 'Budjetissa on vielä tilaa')
                    """)
        }
        let database = try AppDatabase(writer: queue)
        try await withTemporaryDirectory { root in
            let store = SessionStore(database: database, storage: StorageLocation(root: root))
            let matches = try await store.searchTranscripts(SearchQuery("budjet"))
            #expect(matches[1]?.count == 2)
            #expect(matches[1]?.firstStartMs == 0)
            #expect(matches[1]?.firstText == "Puhuimme budjetista eilen")
        }
        try checkIntegrity(database)
    }

    @Test func aSearchForAStemFindsInflectedFinnishWords() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["Tämä mahtuu budjetissa", "Ei mitään muuta"])
            #expect(try await search(store, "budjet")[id]?.count == 1)
            #expect(try await search(store, "BUDJETISSA")[id]?.count == 1)
            #expect(try await search(store, "mitään")[id]?.count == 1)
            #expect(try await search(store, "mitaan")[id]?.count == 1)
            #expect(try await search(store, "budjetti").isEmpty)
        }
    }

    @Test func everyIndexedTermMustBeInTheSameSegment() async throws {
        try await withStore { store in
            let both = try create(store, title: "Both", at: 0)
            let apart = try create(store, title: "Apart", at: 100)
            try save(store, both, ["Nothing here", "The budget plan is ready", "A second budget plan, again", "Only budget"])
            try save(store, apart, ["The budget is ready", "The plan is ready"])
            let matches = try await search(store, "budget plan")
            #expect(Set(matches.keys) == [both])
            #expect(matches[both] == TranscriptMatch(count: 2, firstStartMs: 5_000, firstText: "The budget plan is ready"))
            #expect(try await search(store, "plan budget") == matches)
        }
    }

    @Test func theFirstMatchIsTheEarliestSegmentOfTheSession() async throws {
        try await withStore { store in
            let id = try create(store)
            let segments = [
                Segment(sessionID: id, track: .system, startMs: 20_000, endMs: 24_000, text: "Later budget remark", language: nil),
                Segment(sessionID: id, track: .microphone, startMs: 10_000, endMs: 14_000, text: "Earlier budget remark", language: nil),
                Segment(sessionID: id, track: .microphone, startMs: 30_000, endMs: 34_000, text: "No match", language: nil),
            ]
            try store.saveTranscript(for: id, segments: segments, language: nil, model: "m")
            let match = try #require(try await search(store, "budget")[id])
            #expect(match == TranscriptMatch(count: 2, firstStartMs: 10_000, firstText: "Earlier budget remark"))
        }
    }

    @Test func termsShorterThanThreeCharactersAreIgnored() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["The budget is fine"])
            #expect(try await search(store, "is").isEmpty)
            #expect(try await search(store, "").isEmpty)
            #expect(try await search(store, "budget is")[id]?.count == 1)
            #expect(try await search(store, "budget zz")[id]?.count == 1)
        }
    }

    @Test func queryCharactersAreNeverFts5Syntax() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["He said \"hello\" to the AND OR NOT crowd", "star* and a-b and NEAR(x y)"])
            #expect(try await search(store, "\"hello\"")[id]?.count == 1)
            #expect(try await search(store, "said \"hello\"")[id]?.count == 1)
            #expect(try await search(store, "AND OR NOT")[id]?.count == 1)
            #expect(try await search(store, "star*")[id]?.count == 1)
            #expect(try await search(store, "NEAR(x")[id]?.count == 1)
            #expect(try await search(store, "a-b")[id]?.count == 1)
            _ = try await search(store, "\"")
            _ = try await search(store, "\"\"\" \"\"\"")
            _ = try await search(store, "^ column:text ( ) -")
        }
    }

    @Test func savingATranscriptAgainLeavesNoStaleHits() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["The budget is ready", "Another budget line"])
            #expect(try await search(store, "budget")[id]?.count == 2)
            try save(store, id, ["The forecast is ready"])
            #expect(try await search(store, "budget").isEmpty)
            #expect(try await search(store, "forecast")[id]?.count == 1)
            try store.saveTranscript(for: id, segments: [], language: nil, model: "m")
            #expect(try await search(store, "forecast").isEmpty)
            try checkIntegrity(store.database)
        }
    }

    @Test func editingASegmentUpdatesTheIndex() async throws {
        try await withStore { store in
            let id = try create(store)
            try save(store, id, ["The budget is ready"])
            try await store.database.writer.write { db in
                try db.execute(sql: "UPDATE segment SET text = 'The forecast is ready' WHERE sessionID = ?", arguments: [id])
            }
            #expect(try await search(store, "budget").isEmpty)
            #expect(try await search(store, "forecast")[id]?.count == 1)
            try checkIntegrity(store.database)
        }
    }

    @Test func deletingASessionRemovesItsHits() async throws {
        try await withStore { store in
            let kept = try create(store, title: "Kept", at: 0)
            let deleted = try create(store, title: "Deleted", at: 100)
            try save(store, kept, ["The budget is ready"])
            try save(store, deleted, ["The budget is not ready", "Budget again"])
            #expect(Set(try await search(store, "budget").keys) == [kept, deleted])
            try store.deleteSession(id: deleted)
            #expect(Set(try await search(store, "budget").keys) == [kept])
            try checkIntegrity(store.database)
        }
    }

    @Test func aSessionWithoutTranscriptHasNoHits() async throws {
        try await withStore { store in
            _ = try create(store, title: "Budget")
            #expect(try await search(store, "budget").isEmpty)
        }
    }
}
