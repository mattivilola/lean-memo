// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct ScreenshotStoreTests {
    private let fileManager = FileManager.default

    private func withStore(_ body: (SessionStore, StorageLocation) throws -> Void) throws {
        try withTemporaryDirectory { root in
            let location = StorageLocation(root: root)
            try body(SessionStore(database: AppDatabase.inMemory(), storage: location), location)
        }
    }

    private func screenshot(sessionID: Int64? = nil, at offset: TimeInterval = 0, path: String = "Screenshots/2026-12/a.heic") -> Screenshot {
        Screenshot(
            sessionID: sessionID, takenAt: date(offset), offsetMs: sessionID == nil ? nil : 1_000, relativePath: path, width: 3_024,
            height: 1_964, displayName: "Built-in Retina Display", text: nil, textStatus: .pending)
    }

    private func write(_ relativePath: String, in location: StorageLocation) throws {
        let file = location.url(forRelativePath: relativePath)
        try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("picture".utf8).write(to: file)
    }

    @Test func migrationFromV2KeepsDataAndAddsTheTable() throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try AppDatabase.migrator.migrate(queue, upTo: "v2")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath)
                    VALUES ('note', 'Old', '2026-12-08 14:00:00.000', 'done', 'Sessions/old')
                    """)
        }
        let database = try AppDatabase(writer: queue)
        #expect(try database.writer.read { db in try Session.fetchCount(db) } == 1)
        #expect(try database.writer.read { db in try Screenshot.fetchCount(db) } == 0)
    }

    @Test func insertAndFetchInTheOrderTheyWereTaken() throws {
        try withStore { store, _ in
            let session = try store.createSession(kind: .note, appID: nil, appName: nil, title: "Note", startedAt: date(), calendar: utcCalendar)
            let id = try #require(session.id)
            let second = try store.insertScreenshot(screenshot(sessionID: id, at: 20, path: "b.heic"))
            let first = try store.insertScreenshot(screenshot(sessionID: id, at: 10, path: "a.heic"))
            let loose = try store.insertScreenshot(screenshot(at: 30, path: "c.heic"))
            #expect(first.id != nil && second.id != nil && loose.id != nil)
            #expect(try store.screenshots(for: id) == [first, second])
            #expect(try store.allScreenshots() == [loose, second, first])
            let firstID = try #require(first.id)
            #expect(try store.screenshot(id: firstID) == first)
            #expect(first.textStatus == .pending && first.text == nil)
        }
    }

    @Test func textIsStoredOrMarkedFailed() throws {
        try withStore { store, _ in
            let done = try #require(try store.insertScreenshot(screenshot(path: "a.heic")).id)
            let empty = try #require(try store.insertScreenshot(screenshot(path: "b.heic")).id)
            let failed = try #require(try store.insertScreenshot(screenshot(path: "c.heic")).id)
            try store.saveScreenshotText("Budget 2027", for: done)
            try store.saveScreenshotText("", for: empty)
            try store.failScreenshotText(for: failed)
            #expect(try store.screenshot(id: done)?.text == "Budget 2027")
            #expect(try store.screenshot(id: done)?.textStatus == .done)
            #expect(try store.screenshot(id: empty)?.text == "")
            #expect(try store.screenshot(id: empty)?.textStatus == .done)
            #expect(try store.screenshot(id: failed)?.text == nil)
            #expect(try store.screenshot(id: failed)?.textStatus == .failed)
            #expect(try store.screenshotsAwaitingText().isEmpty)
        }
    }

    @Test func screenshotsAwaitingTextAreOldestFirst() throws {
        try withStore { store, _ in
            let late = try store.insertScreenshot(screenshot(at: 50, path: "b.heic"))
            let early = try store.insertScreenshot(screenshot(at: 5, path: "a.heic"))
            let done = try #require(try store.insertScreenshot(screenshot(at: 1, path: "c.heic")).id)
            try store.saveScreenshotText("x", for: done)
            #expect(try store.screenshotsAwaitingText() == [early, late])
        }
    }

    @Test func deletingAScreenshotRemovesItsFileAndRow() throws {
        try withStore { store, location in
            try write("Screenshots/2026-12/a.heic", in: location)
            try write("Screenshots/2026-12/b.heic", in: location)
            let first = try #require(try store.insertScreenshot(screenshot(path: "Screenshots/2026-12/a.heic")).id)
            let second = try #require(try store.insertScreenshot(screenshot(path: "Screenshots/2026-12/b.heic")).id)
            try store.deleteScreenshot(id: first)
            #expect(try store.screenshot(id: first) == nil)
            #expect(!fileManager.fileExists(atPath: location.url(forRelativePath: "Screenshots/2026-12/a.heic").path))
            #expect(try store.screenshot(id: second) != nil)
            #expect(fileManager.fileExists(atPath: location.url(forRelativePath: "Screenshots/2026-12/b.heic").path))
        }
    }

    @Test func deletingAScreenshotWhoseFileIsGoneStillRemovesTheRow() throws {
        try withStore { store, _ in
            let id = try #require(try store.insertScreenshot(screenshot()).id)
            try store.deleteScreenshot(id: id)
            #expect(try store.screenshot(id: id) == nil)
            try store.deleteScreenshot(id: id)
        }
    }

    @Test func deletingASessionRemovesItsScreenshotsAndFolder() throws {
        try withStore { store, location in
            let session = try store.createSession(kind: .note, appID: nil, appName: nil, title: "Note", startedAt: date(), calendar: utcCalendar)
            let id = try #require(session.id)
            let path = session.folderPath + "/screenshot-140000.heic"
            try write(path, in: location)
            _ = try store.insertScreenshot(screenshot(sessionID: id, path: path))
            let other = try #require(try store.insertScreenshot(screenshot(path: "Screenshots/2026-12/z.heic")).id)
            try store.deleteSession(id: id)
            #expect(try store.screenshots(for: id).isEmpty)
            #expect(!fileManager.fileExists(atPath: location.url(forRelativePath: path).path))
            #expect(try store.screenshot(id: other) != nil)
        }
    }
}
