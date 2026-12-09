// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct ScreenshotSearchTests {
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

    @discardableResult
    private func insert(
        _ store: SessionStore, sessionID: Int64?, seconds: Int, text: String?, described: String? = nil
    ) throws -> Int64 {
        let screenshot = try store.insertScreenshot(
            Screenshot(
                sessionID: sessionID, takenAt: date(TimeInterval(seconds)), offsetMs: sessionID == nil ? nil : seconds * 1_000,
                relativePath: "s\(seconds)-\(UUID().uuidString).heic", width: 10, height: 10, displayName: "D", text: text,
                textStatus: text == nil ? .pending : .done))
        let id = try #require(screenshot.id)
        if let described {
            try store.saveDescription(
                ScreenshotDescription(kind: .slide, app: nil, title: nil, description: described, people: [], companies: [], keywords: []),
                source: AISource(model: "m", host: "h", isLocal: false), at: date(), for: id)
        }
        return id
    }

    private func search(_ store: SessionStore, _ text: String) async throws -> [Int64: ScreenshotMatch] {
        try await store.searchScreenshots(SearchQuery(text))
    }

    @Test func eachSessionHasTheNumberOfMatchingScreenshotsAndTheFirstOne() async throws {
        try await withStore { store in
            let first = try create(store, title: "First")
            let second = try create(store, title: "Second", at: 100)
            let late = try insert(store, sessionID: first, seconds: 90, text: "Budget for next year")
            let early = try insert(store, sessionID: first, seconds: 20, text: "The budget table")
            try insert(store, sessionID: first, seconds: 40, text: "Something else")
            let other = try insert(store, sessionID: second, seconds: 10, text: "Budget")
            _ = late
            let result = try await search(store, "budget")
            #expect(result.keys.sorted() == [first, second])
            #expect(result[first]?.count == 2)
            #expect(result[first]?.firstScreenshotID == early)
            #expect(result[first]?.firstOffsetMs == 20_000)
            #expect(result[first]?.text == "The budget table")
            #expect(result[second] == ScreenshotMatch(count: 1, firstScreenshotID: other, firstOffsetMs: 10_000, text: "Budget"))
        }
    }

    @Test func theDescriptionIsSearchedToo() async throws {
        try await withStore { store in
            let id = try create(store)
            let shot = try insert(store, sessionID: id, seconds: 5, text: "x1 y1", described: "A chart of quarterly revenue by region.")
            let result = try await search(store, "revenue")
            #expect(result[id]?.firstScreenshotID == shot)
            #expect(result[id]?.text == "A chart of quarterly revenue by region.")
        }
    }

    @Test func theTextShownIsTheRecognisedTextWhenItHasTheTerms() async throws {
        try await withStore { store in
            let id = try create(store)
            try insert(store, sessionID: id, seconds: 5, text: "Pricing table", described: "A table about pricing of plans.")
            #expect(try await search(store, "pricing")[id]?.text == "Pricing table")
            #expect(try await search(store, "plans")[id]?.text == "A table about pricing of plans.")
        }
    }

    @Test func everyTermMustBeInTheScreenshotButMayBeSplitBetweenTextAndDescription() async throws {
        try await withStore { store in
            let id = try create(store)
            let shot = try insert(store, sessionID: id, seconds: 5, text: "Pricing table", described: "A chart of revenue.")
            try insert(store, sessionID: id, seconds: 9, text: "Pricing only")
            let result = try await search(store, "pricing revenue")
            #expect(result[id]?.count == 1)
            #expect(result[id]?.firstScreenshotID == shot)
            #expect(try await search(store, "pricing zebra").isEmpty)
        }
    }

    @Test func caseDiacriticsAndPartsOfWordsDoNotMatter() async throws {
        try await withStore { store in
            let id = try create(store)
            try insert(store, sessionID: id, seconds: 5, text: nil, described: "Sopimuksen liite, Résumé of the Café plan.")
            for query in ["SOPIMUKS", "resume", "cafe", "liite"] {
                #expect(try await search(store, query)[id] != nil, "\(query)")
            }
        }
    }

    @Test func aScreenshotWithNoRecordingIsNotSearched() async throws {
        try await withStore { store in
            try insert(store, sessionID: nil, seconds: 5, text: "Budget overview")
            #expect(try await search(store, "budget").isEmpty)
        }
    }

    @Test func aMeetingKeptFromTheAIIsSearchedBecauseTheSearchStaysOnTheMac() async throws {
        try await withStore { store in
            let id = try create(store)
            try store.setAIExcluded(true, for: id)
            try insert(store, sessionID: id, seconds: 5, text: "Budget overview")
            #expect(try await search(store, "budget")[id]?.count == 1)
        }
    }

    @Test func aQueryWithNoIndexedTermFindsNothing() async throws {
        try await withStore { store in
            let id = try create(store)
            try insert(store, sessionID: id, seconds: 5, text: "ab cd")
            #expect(try await search(store, "").isEmpty)
            #expect(try await search(store, "ab").isEmpty)
        }
    }

    @Test func quotesAndOperatorsInTheQueryAreHarmless() async throws {
        try await withStore { store in
            let id = try create(store)
            try insert(store, sessionID: id, seconds: 5, text: #"Plan "A" and NOT this"#)
            for query in [#"plan "A""#, "NOT", "plan*", "a OR b", "(plan"] { _ = try await search(store, query) }
            #expect(try await search(store, "plan")[id] != nil)
        }
    }

    // MARK: Text of a match

    @Test func theMatchTextPrefersTheOneWithEveryTerm() {
        #expect(ScreenshotMatch.text(recognised: "alpha beta", description: "alpha", terms: ["alpha", "beta"]) == "alpha beta")
        #expect(ScreenshotMatch.text(recognised: "alpha", description: "alpha beta", terms: ["alpha", "beta"]) == "alpha beta")
        #expect(ScreenshotMatch.text(recognised: "alpha", description: "beta", terms: ["alpha", "beta"]) == "alpha")
        #expect(ScreenshotMatch.text(recognised: nil, description: "beta", terms: ["beta"]) == "beta")
        #expect(ScreenshotMatch.text(recognised: "", description: nil, terms: ["beta"]) == "")
    }
}

/// A library of 5 000 screenshots, such as a few hundred meetings with automatic screenshots make. Search is measured on a developer's
/// Mac, not on a shared CI machine, where `CI` is set.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil, "speed is measured on a developer's Mac, not on a shared CI machine"))
struct ScreenshotSearchSpeedTests {
    private static let words = [
        "budget", "meeting", "schedule", "customer", "launch", "review", "planning", "support", "pricing", "release", "roadmap", "team",
        "quarter", "feedback", "contract", "invoice", "deadline", "proposal", "product", "marketing", "design", "update", "report", "risk",
        "sopimus", "asiakas", "julkaisu", "kokous", "aikataulu", "tiimi", "palaute", "päätös",
    ]

    @Test func searchingFiveThousandScreenshotsIsFast() async throws {
        let database = try AppDatabase.inMemory()
        try await database.writer.write { db in
            let session = try db.makeStatement(
                sql: "INSERT INTO session (kind, title, startedAt, status, folderPath) VALUES ('meeting', ?, '2026-12-08 14:00:00.000', 'done', ?)")
            let screenshot = try db.makeStatement(
                sql: """
                    INSERT INTO screenshot (sessionID, takenAt, offsetMs, relativePath, width, height, displayName, text, textStatus, origin,
                                            description, descriptionText)
                    VALUES (?, ?, ?, ?, 100, 50, 'D', ?, 'done', 'timed', NULL, ?)
                    """)
            var state: UInt64 = 7
            func word() -> String {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let draw = Double(state >> 11) / Double(1 << 53)
                return Self.words[Int(draw * draw * Double(Self.words.count))]
            }
            for id in 1...200 {
                try session.execute(arguments: ["Meeting \(id)", "Sessions/\(id)"])
                for index in 0..<25 {
                    let text = (0..<30).map { _ in word() }.joined(separator: " ")
                    let description = (0..<45).map { _ in word() }.joined(separator: " ")
                    try screenshot.execute(arguments: [id, "2026-12-08 14:\(String(format: "%02d", index)):00.000", index * 60_000, "s\(id)-\(index).heic", text, description])
                }
            }
        }
        let store = SessionStore(database: database, storage: StorageLocation(root: FileManager.default.temporaryDirectory))
        let clock = ContinuousClock()
        func time(_ text: String) async throws -> (Duration, Int) {
            let query = SearchQuery(text)
            _ = try await store.searchScreenshots(query)
            var best = Duration.seconds(100)
            var result: [Int64: ScreenshotMatch] = [:]
            for _ in 0..<5 {
                let start = clock.now
                result = try await store.searchScreenshots(query)
                best = min(best, clock.now - start)
            }
            return (best, result.count)
        }
        let common = try await time("budget")
        let twoWords = try await time("budget julkaisu")
        let rare = try await time("palaut")
        #expect(common.1 > 0 && twoWords.1 > 0 && rare.1 > 0)
        #expect(common.0 < .milliseconds(150))
        #expect(twoWords.0 < .milliseconds(150))
        #expect(rare.0 < .milliseconds(150))
        try await database.writer.write { db in
            try db.execute(sql: "INSERT INTO screenshot_fts(screenshot_fts, rank) VALUES('integrity-check', 1)")
        }
    }
}
