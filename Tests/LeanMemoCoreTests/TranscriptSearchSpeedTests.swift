// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

/// A library of 1 000 sessions with 500 000 transcript segments, which is more than years of daily meetings. Building it takes
/// about ten seconds, so this runs only when `LEANMEMO_SEARCH_BENCHMARK` is set. The words are drawn from a short list, so the
/// common ones are in a quarter of the segments: a harsher test than real speech.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LEANMEMO_SEARCH_BENCHMARK"] != nil)) struct TranscriptSearchSpeedTests {
    private static let english = [
        "budget", "meeting", "schedule", "customer", "launch", "review", "planning", "support", "pricing", "release", "roadmap", "team",
        "quarter", "feedback", "contract", "invoice", "deadline", "proposal", "product", "marketing", "design", "update", "report", "risk",
        "decision", "action", "owner", "status", "priority", "forecast", "revenue", "hiring", "training", "partner", "supplier", "order",
        "delivery", "quality", "security", "privacy", "backup", "server", "mobile", "website", "campaign", "event", "budgeting", "agenda",
        "the", "and", "that", "with", "this", "from", "have", "will", "about", "next", "week", "month", "year", "today", "tomorrow", "thanks",
    ]
    private static let finnish = [
        "budjetti", "budjetissa", "kokous", "kokouksessa", "aikataulu", "aikataulusta", "asiakas", "asiakkaalle", "julkaisu", "julkaisun",
        "suunnitelma", "tuki", "hinnoittelu", "versio", "tiimi", "neljännes", "palaute", "sopimus", "sopimuksen", "lasku", "määräaika",
        "ehdotus", "tuote", "markkinointi", "suunnittelu", "päivitys", "raportti", "riski", "päätös", "vastuuhenkilö", "tilanne",
        "ennuste", "liikevaihto", "rekrytointi", "koulutus", "kumppani", "toimittaja", "tilaus", "toimitus", "laatu", "tietoturva",
        "yksityisyys", "varmuuskopio", "palvelin", "verkkosivusto", "kampanja", "tapahtuma", "esityslista", "kiitos", "huomenna", "tänään",
        "ja", "että", "mutta", "tämä", "viikolla", "kuussa", "vuonna", "seuraava", "pitää", "voidaan", "sitten", "myös",
    ]

    /// A small deterministic generator, so every run searches the same library.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private func makeLibrary(at url: URL, sessions: Int, segmentsPerSession: Int) throws {
        let vocabulary = Self.english + Self.finnish
        var random = Generator(state: 42)
        let queue = try DatabaseQueue(path: url.path)
        try AppDatabase.migrator.migrate(queue, upTo: "v3")
        try queue.write { db in
            let session = try db.makeStatement(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath, transcriptStatus)
                    VALUES ('meeting', ?, '2026-12-08 14:00:00.000', 'done', ?, 'done')
                    """)
            let segment = try db.makeStatement(
                sql: "INSERT INTO segment (sessionID, track, startMs, endMs, text) VALUES (?, 'microphone', ?, ?, ?)")
            for id in 1...sessions {
                try session.execute(arguments: ["Meeting \(id)", "Sessions/\(id)"])
                for index in 0..<segmentsPerSession {
                    let words = (0..<Int.random(in: 8...18, using: &random)).map { _ -> String in
                        // Squaring the draw makes the first words of the list much more common than the last ones.
                        let draw = Double.random(in: 0..<1, using: &random)
                        return vocabulary[Int(draw * draw * Double(vocabulary.count))]
                    }
                    try segment.execute(arguments: [id, index * 5_000, index * 5_000 + 4_000, words.joined(separator: " ").capitalized])
                }
            }
        }
        try queue.close()
    }

    @Test func searchingHalfAMillionSegmentsIsFast() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "library.sqlite")
        let clock = ContinuousClock()
        try makeLibrary(at: file, sessions: 1_000, segmentsPerSession: 500)
        var database: AppDatabase?
        let migration = try clock.measure { database = try AppDatabase(url: file) }
        let store = SessionStore(database: try #require(database), storage: StorageLocation(root: directory))
        print("search benchmark: migrating 500 000 segments to the index took \(migration)")

        func time(_ text: String) async throws -> (Duration, Int, Int) {
            let query = SearchQuery(text)
            _ = try await store.searchTranscripts(query)
            var best = Duration.seconds(100)
            var result: [Int64: TranscriptMatch] = [:]
            for _ in 0..<5 {
                let start = clock.now
                result = try await store.searchTranscripts(query)
                best = min(best, clock.now - start)
            }
            print("search benchmark: \"\(text)\": \(best), \(result.count) sessions, \(result.values.map(\.count).reduce(0, +)) segments")
            return (best, result.count, result.values.map(\.count).reduce(0, +))
        }
        let common = try await time("customer")
        let twoWords = try await time("customer julkaisu")
        let lessCommon = try await time("budgeting")
        let inflected = try await time("sopimuks")
        #expect(common.1 > 0 && twoWords.1 > 0 && lessCommon.1 > 0 && inflected.1 > 0)
        #expect(common.0 < .milliseconds(150))
        #expect(twoWords.0 < .milliseconds(50))
        #expect(lessCommon.0 < .milliseconds(150))
        #expect(inflected.0 < .milliseconds(150))
        try await database?.writer.write { db in
            try db.execute(sql: "INSERT INTO segment_fts(segment_fts, rank) VALUES('integrity-check', 1)")
        }
    }
}
