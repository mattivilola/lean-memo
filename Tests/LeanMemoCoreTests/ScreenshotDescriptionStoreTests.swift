// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct ScreenshotDescriptionStoreTests {
    private func withStore(_ body: (SessionStore) async throws -> Void) async throws {
        try await withTemporaryDirectory { root in
            try await body(SessionStore(database: AppDatabase.inMemory(), storage: StorageLocation(root: root)))
        }
    }

    private func create(_ store: SessionStore, title: String = "Call") throws -> Int64 {
        let session = try store.createSession(kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: date(), calendar: utcCalendar)
        return try #require(session.id)
    }

    private func insert(_ store: SessionStore, sessionID: Int64?, text: String? = nil, seconds: Int = 0) throws -> Int64 {
        let screenshot = try store.insertScreenshot(
            Screenshot(
                sessionID: sessionID, takenAt: date(TimeInterval(seconds)), offsetMs: seconds * 1_000, relativePath: "s\(seconds).heic", width: 10,
                height: 10, displayName: "D", text: text, textStatus: text == nil ? .pending : .done))
        return try #require(screenshot.id)
    }

    private let slide = ScreenshotDescription(
        kind: .videoCall, app: "Teams", title: "Weekly planning", description: "Three people on a call about the Northwind launch.",
        people: ["Anna Virtanen"], companies: ["Northwind"], keywords: ["launch", "call"])
    private let source = AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false)

    private func search(_ store: SessionStore, _ text: String) async throws -> [Int64: ScreenshotMatch] {
        try await store.searchScreenshots(SearchQuery(text))
    }

    private func checkIntegrity(_ database: AppDatabase) throws {
        try database.writer.write { db in
            #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
            try db.execute(sql: "INSERT INTO screenshot_fts(screenshot_fts, rank) VALUES('integrity-check', 1)")
        }
    }

    // MARK: Migration

    @Test func aDatabaseAtVersionSixMigratesAndItsScreenshotsAreSearchable() async throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try AppDatabase.migrator.migrate(queue, upTo: "v6")
        try await queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath)
                    VALUES ('meeting', 'Zoom', '2026-12-08 14:00:00.000', 'done', 'Sessions/old')
                    """)
            try db.execute(
                sql: """
                    INSERT INTO screenshot (sessionID, takenAt, offsetMs, relativePath, width, height, displayName, text, textStatus, origin)
                    VALUES (1, '2026-12-08 14:01:00.000', 60000, 'a.heic', 100, 50, 'Display', 'Pricing for the annual plan', 'done', 'timed'),
                           (1, '2026-12-08 14:02:00.000', 120000, 'b.heic', 100, 50, 'Display', NULL, 'pending', 'manual')
                    """)
        }
        let database = try AppDatabase(writer: queue)
        try await withTemporaryDirectory { root in
            let store = SessionStore(database: database, storage: StorageLocation(root: root))
            let session = try #require(try store.session(id: 1))
            #expect(!session.titleIsAutomatic)
            let screenshots = try store.screenshots(for: 1)
            #expect(screenshots.count == 2)
            #expect(screenshots.allSatisfy { $0.description == nil && $0.descriptionText == nil && $0.describedAt == nil })
            #expect(screenshots.first?.text == "Pricing for the annual plan")
            #expect(try await search(store, "annual").keys.sorted() == [1])
            try checkIntegrity(database)
        }
    }

    @Test func aFreshDatabaseHasTheSameColumnsAndTheIndex() throws {
        let database = try AppDatabase.inMemory()
        try database.writer.read { db in
            let screenshot = try db.columns(in: "screenshot").map(\.name)
            for name in ["description", "descriptionText", "descriptionModel", "descriptionHost", "descriptionIsLocal", "describedAt"] {
                #expect(screenshot.contains(name), "\(name)")
            }
            #expect(try db.columns(in: "session").map(\.name).contains("titleIsAutomatic"))
            #expect(try db.tableExists("screenshot_fts"))
        }
    }

    // MARK: Saving

    @Test func aDescriptionIsSavedWithWhereItCameFrom() async throws {
        try await withStore { store in
            let shot = try insert(store, sessionID: try create(store))
            try store.saveDescription(slide, source: source, at: date(500), for: shot)
            let stored = try #require(try store.screenshot(id: shot))
            #expect(stored.description == slide)
            #expect(stored.descriptionSource == source)
            #expect(stored.describedAt == date(500))
            #expect(stored.descriptionText == slide.searchText)
        }
    }

    @Test func theSearchTextHasEveryPartOfTheDescription() {
        let text = slide.searchText
        for part in ["Weekly planning", "Teams", "Three people on a call", "Anna Virtanen", "Northwind", "launch", "call"] {
            #expect(text.contains(part), "\(part)")
        }
        let bare = ScreenshotDescription(kind: .other, app: nil, title: nil, description: "Only this.", people: [], companies: [], keywords: [])
        #expect(bare.searchText == "Only this.")
    }

    @Test func everyKindSurvivesTheDatabase() async throws {
        try await withStore { store in
            let id = try create(store)
            for (index, kind) in ScreenshotKind.allCases.enumerated() {
                let shot = try insert(store, sessionID: id, seconds: index)
                var description = slide
                description.kind = kind
                try store.saveDescription(description, source: source, at: date(), for: shot)
                #expect(try store.screenshot(id: shot)?.description?.kind == kind)
            }
        }
    }

    @Test func savingForAScreenshotThatIsGoneDoesNothing() async throws {
        try await withStore { store in
            try store.saveDescription(slide, source: source, at: date(), for: 999)
            try store.removeDescription(for: 999)
        }
    }

    // MARK: Index

    @Test func theDescriptionIsSearchableAndTheOldOneStopsBeingWhenReplaced() async throws {
        try await withStore { store in
            let id = try create(store)
            let shot = try insert(store, sessionID: id, text: "Recognised words")
            try store.saveDescription(slide, source: source, at: date(), for: shot)
            #expect(try await search(store, "northwind")[id]?.firstScreenshotID == shot)
            #expect(try await search(store, "recognised")[id]?.firstScreenshotID == shot)
            var replaced = slide
            replaced.description = "A spreadsheet of invoices."
            replaced.companies = []
            replaced.people = []
            replaced.keywords = ["invoice"]
            try store.saveDescription(replaced, source: source, at: date(), for: shot)
            #expect(try await search(store, "northwind").isEmpty)
            #expect(try await search(store, "invoices")[id]?.firstScreenshotID == shot)
            try checkIntegrity(store.database)
        }
    }

    @Test func removingTheDescriptionRemovesItFromTheIndexButKeepsTheText() async throws {
        try await withStore { store in
            let id = try create(store)
            let shot = try insert(store, sessionID: id, text: "Recognised words")
            try store.saveDescription(slide, source: source, at: date(), for: shot)
            try store.removeDescription(for: shot)
            let stored = try #require(try store.screenshot(id: shot))
            #expect(stored.description == nil && stored.descriptionText == nil && stored.descriptionSource == nil && stored.describedAt == nil)
            #expect(try await search(store, "northwind").isEmpty)
            #expect(try await search(store, "recognised")[id] != nil)
            try checkIntegrity(store.database)
        }
    }

    @Test func theTextReadLaterIsAddedToTheIndexNextToTheDescription() async throws {
        try await withStore { store in
            let id = try create(store)
            let shot = try insert(store, sessionID: id)
            try store.saveDescription(slide, source: source, at: date(), for: shot)
            try store.saveScreenshotText("Budget overview", for: shot)
            #expect(try await search(store, "budget")[id] != nil)
            #expect(try await search(store, "northwind")[id] != nil)
            try checkIntegrity(store.database)
        }
    }

    @Test func deletingASessionRemovesItsScreenshotsFromTheIndex() async throws {
        try await withStore { store in
            let id = try create(store)
            let shot = try insert(store, sessionID: id, text: "Budget overview")
            try store.saveDescription(slide, source: source, at: date(), for: shot)
            try store.deleteSession(id: id)
            #expect(try store.screenshot(id: shot) == nil)
            #expect(try await search(store, "budget").isEmpty)
            #expect(try await search(store, "northwind").isEmpty)
            try checkIntegrity(store.database)
        }
    }

    // MARK: Observation

    @Test func theScreenshotsOfASessionAreObservedInTheOrderTheyWereTaken() async throws {
        try await withStore { store in
            let id = try create(store)
            let late = try insert(store, sessionID: id, seconds: 30)
            let early = try insert(store, sessionID: id, seconds: 5)
            var iterator = store.observeScreenshots(for: id).makeAsyncIterator()
            let first = try await iterator.next()
            #expect(first?.map(\.id) == [early, late])
            try store.saveDescription(slide, source: source, at: date(), for: early)
            let second = try await iterator.next()
            #expect(second?.first?.description == slide)
        }
    }

    // MARK: Text for the AI

    @Test func theAIIsToldTheDescriptionOrElseTheRecognisedTextCutShort() async throws {
        try await withStore { store in
            let id = try create(store)
            let plain = try insert(store, sessionID: id, text: "  " + String(repeating: "a", count: Screenshot.maxPromptTextLength + 50) + " ")
            let described = try insert(store, sessionID: id, text: "Ignored", seconds: 1)
            let empty = try insert(store, sessionID: id, seconds: 2)
            try store.saveDescription(slide, source: source, at: date(), for: described)
            #expect(try store.screenshot(id: plain)?.textForAI == String(repeating: "a", count: Screenshot.maxPromptTextLength))
            #expect(try store.screenshot(id: described)?.textForAI == slide.description)
            #expect(try store.screenshot(id: empty)?.textForAI == "")
        }
    }

    // MARK: Notes

    @Test func notesWrittenBeforeTheFullTemplateStillDecode() throws {
        let old = #"{"summary":"S","decisions":[{"text":"D","startMs":1000}],"actionItems":[{"text":"A","owner":"Anna","startMs":null}],"openQuestions":[]}"#
        let content = try JSONDecoder().decode(NotesContent.self, from: Data(old.utf8))
        #expect(content == NotesContent(
            summary: "S", decisions: [.init(text: "D", startMs: 1_000)], actionItems: [.init(text: "A", owner: "Anna", due: nil, startMs: nil)],
            openQuestions: []))
        #expect(content.title == nil && content.participants.isEmpty && content.topics.isEmpty && content.companies.isEmpty)
        #expect(content.placeMentioned == nil)
    }

    @Test func theFullTemplateSurvivesTheDatabase() async throws {
        try await withStore { store in
            let id = try create(store)
            let content = NotesContent(
                title: "Launch", summary: "S", participants: [.init(name: "Anna", detail: "Northwind")],
                topics: [.init(title: "Pricing", summary: "Settled.", startMs: 3_000)], decisions: [.init(text: "D", startMs: 1)],
                actionItems: [.init(text: "A", owner: "Anna", due: "Friday", startMs: 2)], openQuestions: [.init(text: "Q", startMs: nil)],
                companies: ["Northwind"], placeMentioned: "Madrid")
            let notes = SessionNotes(sessionID: id, content: content, model: "m", endpointHost: "h", isLocal: false, createdAt: date())
            try store.saveNotes(notes)
            #expect(try store.notes(for: id) == notes)
        }
    }

    @Test func anOldNotesRowReadsFromTheDatabase() async throws {
        try await withStore { store in
            let id = try create(store)
            try store.database.writer.write { db in
                try db.execute(
                    sql: "INSERT INTO note (sessionID, content, model, endpointHost, isLocal, createdAt) VALUES (?, ?, 'm', 'h', 0, '2026-12-08 14:00:00.000')",
                    arguments: [id, #"{"summary":"Old","decisions":[],"actionItems":[],"openQuestions":[]}"#])
            }
            #expect(try store.notes(for: id)?.content.summary == "Old")
        }
    }
}
