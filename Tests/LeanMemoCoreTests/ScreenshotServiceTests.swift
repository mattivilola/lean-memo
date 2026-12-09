// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import LeanMemoCore

@MainActor
private final class Harness {
    let root: URL
    let store: SessionStore
    let capturer = FakeScreenCapturer()
    let recognizer = FakeTextRecognizer()
    var session: Session?
    var isPaused = false
    var clock = date(3_600)
    private(set) var events: [ScreenshotEvent] = []
    private(set) var service: ScreenshotService!

    init(storeAvailable: Bool = true) throws {
        root = try makeTemporaryDirectory()
        store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        service = ScreenshotService(
            store: storeAvailable ? store : nil, capturer: capturer, recognizer: recognizer, activeSession: { [unowned self] in session },
            isPaused: { [unowned self] in isPaused }, now: { [unowned self] in clock }, calendar: utcCalendar)
        service.onEvent = { [unowned self] in events.append($0) }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    func startSession(at offset: TimeInterval = 0) throws {
        session = try store.createSession(kind: .meeting, appID: "zoom", appName: "Zoom", title: "Zoom", startedAt: date(offset), calendar: utcCalendar)
    }

    func take() async {
        await service.take(at: CGPoint(x: 10, y: 20))
        await service.idle()
    }

    var savedScreenshots: [Screenshot] {
        events.compactMap { if case .saved(let screenshot, _, _) = $0 { screenshot } else { nil } }
    }

    var savedTitles: [String?] {
        events.compactMap { if case .saved(_, let title, _) = $0 { .some(title) } else { nil } }
    }

    var files: [String] {
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "heic" }.map { $0.resolvingSymlinksInPath().path.replacingOccurrences(of: root.resolvingSymlinksInPath().path + "/", with: "") }.sorted()
    }

    func eventNames() -> [String] {
        events.map {
            switch $0 {
            case .flash: "flash"
            case .saved: "saved"
            case .paused: "paused"
            case .permissionNeeded: "permissionNeeded"
            case .failed: "failed"
            }
        }
    }
}

@MainActor
@Suite struct ScreenshotServiceTests {
    private func withHarness(storeAvailable: Bool = true, _ body: (Harness) async throws -> Void) async throws {
        let harness = try Harness(storeAvailable: storeAvailable)
        defer { harness.cleanUp() }
        try await body(harness)
    }

    @Test func outsideARecordingThePictureGoesIntoTheMonthFolder() async throws {
        try await withHarness { harness in
            await harness.take()
            #expect(harness.eventNames() == ["flash", "saved"])
            let screenshot = try #require(harness.savedScreenshots.first)
            #expect(screenshot.relativePath == "Screenshots/2026-12/2026-12-08 150000.heic")
            #expect(screenshot.sessionID == nil)
            #expect(screenshot.offsetMs == nil)
            #expect(screenshot.displayName == "Studio Display")
            #expect(screenshot.takenAt == date(3_600))
            #expect(harness.files == ["Screenshots/2026-12/2026-12-08 150000.heic"])
            #expect(harness.capturer.points == [CGPoint(x: 10, y: 20)])
            #expect(harness.savedTitles == [nil])
        }
    }

    @Test func insideARecordingThePictureGoesIntoTheSessionFolderAndIsLinked() async throws {
        try await withHarness { harness in
            try harness.startSession()
            await harness.take()
            let session = try #require(harness.session)
            let screenshot = try #require(harness.savedScreenshots.first)
            #expect(screenshot.relativePath == session.folderPath + "/screenshot-150000.heic")
            #expect(screenshot.sessionID == session.id)
            #expect(screenshot.offsetMs == 3_600_000)
            let sessionID = try #require(session.id)
            let linked = try harness.store.screenshots(for: sessionID)
            #expect(linked.map(\.id) == [screenshot.id])
            #expect(harness.savedTitles == ["Zoom"])
        }
    }

    @Test func theFileAndTheRowAgree() async throws {
        try await withHarness { harness in
            await harness.take()
            let screenshot = try #require(harness.savedScreenshots.first)
            let file = harness.store.storage.url(forRelativePath: screenshot.relativePath)
            let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == screenshot.width && image.height == screenshot.height)
            #expect((screenshot.width, screenshot.height) == (64, 40))
            #expect(image.colorSpace != nil)
            #expect(try harness.store.allScreenshots().map(\.relativePath) == [screenshot.relativePath])
        }
    }

    @Test func aTakenNameGetsACounter() async throws {
        try await withHarness { harness in
            await harness.take()
            await harness.take()
            await harness.take()
            #expect(harness.files == [
                "Screenshots/2026-12/2026-12-08 150000-2.heic", "Screenshots/2026-12/2026-12-08 150000-3.heic",
                "Screenshots/2026-12/2026-12-08 150000.heic",
            ])
            let stored = try harness.store.allScreenshots()
            #expect(stored.count == 3)
        }
    }

    @Test func whilePausedNothingIsCaptured() async throws {
        try await withHarness { harness in
            try harness.startSession()
            harness.isPaused = true
            await harness.take()
            #expect(harness.eventNames() == ["paused"])
            #expect(harness.capturer.points.isEmpty)
            #expect(harness.files.isEmpty)
            let stored = try harness.store.allScreenshots()
            #expect(stored.isEmpty)
        }
    }

    @Test func withoutPermissionNothingIsCapturedAndThePersonIsTold() async throws {
        try await withHarness { harness in
            harness.capturer.isPermitted = false
            await harness.take()
            #expect(harness.eventNames() == ["permissionNeeded"])
            #expect(harness.capturer.points.isEmpty)
            #expect(harness.files.isEmpty)
            let stored = try harness.store.allScreenshots()
            #expect(stored.isEmpty)
        }
    }

    @Test func requestingPermissionIsPassedOn() async throws {
        try await withHarness { harness in
            harness.service.requestPermission()
            #expect(harness.capturer.permissionRequests == 1)
            harness.capturer.isPermitted = false
            #expect(!harness.service.isPermitted)
        }
    }

    @Test func aFailedCaptureLeavesNoFileAndNoRow() async throws {
        try await withHarness { harness in
            harness.capturer.fails = true
            await harness.take()
            #expect(harness.eventNames() == ["failed"])
            #expect(harness.files.isEmpty)
            let stored = try harness.store.allScreenshots()
            #expect(stored.isEmpty)
            #expect(harness.recognizer.calls == 0)
        }
    }

    @Test func aLibraryThatCannotBeOpenedRefusesScreenshots() async throws {
        try await withHarness(storeAvailable: false) { harness in
            await harness.take()
            #expect(harness.eventNames() == ["failed"])
            #expect(harness.capturer.points.isEmpty)
        }
    }

    @Test func aFailedRowRemovesTheFile() async throws {
        try await withHarness { harness in
            // The session is gone from the database, so linking the picture to it breaks the foreign key.
            harness.session = Session(
                id: 99, kind: .note, title: "Gone", startedAt: date(), status: .recording, folderPath: "Sessions/2026-12/gone",
                consentLineCopied: false)
            await harness.take()
            #expect(harness.eventNames() == ["flash", "failed"])
            #expect(harness.files.isEmpty)
            let stored = try harness.store.allScreenshots()
            #expect(stored.isEmpty)
        }
    }

    @Test func theRecognisedTextIsStored() async throws {
        try await withHarness { harness in
            harness.recognizer.text = "Agenda\nBudget"
            await harness.take()
            let id = try #require(harness.savedScreenshots.first?.id)
            let stored = try #require(try harness.store.screenshot(id: id))
            #expect(stored.text == "Agenda\nBudget")
            #expect(stored.textStatus == .done)
        }
    }

    @Test func aTextFailureKeepsTheScreenshot() async throws {
        try await withHarness { harness in
            harness.recognizer.fails = true
            await harness.take()
            let screenshot = try #require(harness.savedScreenshots.first)
            let id = try #require(screenshot.id)
            let stored = try #require(try harness.store.screenshot(id: id))
            #expect(stored.textStatus == .failed)
            #expect(stored.text == nil)
            #expect(harness.files == [screenshot.relativePath])
        }
    }

    @Test func pendingTextIsReadAgainAtLaunch() async throws {
        try await withHarness { harness in
            await harness.take()
            let first = try #require(harness.savedScreenshots.first)
            let id = try #require(first.id)
            // The app quit before the text was read.
            try await harness.store.database.writer.write { db in
                try db.execute(sql: "UPDATE screenshot SET text = NULL, textStatus = 'pending' WHERE id = ?", arguments: [id])
            }
            harness.recognizer.text = "Second reading"
            harness.service.start()
            await harness.service.idle()
            #expect(try harness.store.screenshot(id: id)?.text == "Second reading")
            #expect(try harness.store.screenshot(id: id)?.textStatus == .done)
            #expect(harness.recognizer.calls == 2)
        }
    }

    @Test func pendingTextWhoseFileIsMissingIsMarkedFailed() async throws {
        try await withHarness { harness in
            let screenshot = try harness.store.insertScreenshot(
                Screenshot(
                    sessionID: nil, takenAt: date(), offsetMs: nil, relativePath: "Screenshots/2026-12/missing.heic", width: 1, height: 1,
                    displayName: "Display", text: nil, textStatus: .pending))
            harness.service.start()
            await harness.service.idle()
            let id = try #require(screenshot.id)
            #expect(try harness.store.screenshot(id: id)?.textStatus == .failed)
            #expect(harness.recognizer.calls == 0)
        }
    }

    @Test func switchingLibraryReadsItsPendingText() async throws {
        try await withHarness { harness in
            let other = SessionStore(database: try AppDatabase.inMemory(), storage: harness.store.storage)
            await harness.take()
            let screenshot = try #require(harness.savedScreenshots.first)
            let moved = try other.insertScreenshot(
                Screenshot(
                    sessionID: nil, takenAt: date(), offsetMs: nil, relativePath: screenshot.relativePath, width: 64, height: 40,
                    displayName: "Display", text: nil, textStatus: .pending))
            harness.service.setStore(other)
            await harness.service.idle()
            let id = try #require(moved.id)
            #expect(try other.screenshot(id: id)?.textStatus == .done)
        }
    }

    @Test func theTextReadIsReportedWithTheTextAlreadyStored() async throws {
        try await withHarness { harness in
            var reported: [(id: Int64, text: String?)] = []
            harness.service.onTextRead = { id in reported.append((id, try? harness.store.screenshot(id: id)?.text)) }
            harness.recognizer.text = "Agenda"
            await harness.take()
            let id = try #require(harness.savedScreenshots.first?.id)
            #expect(reported.map(\.id) == [id])
            #expect(reported.first?.text == "Agenda")
        }
    }

    @Test func aTextThatCouldNotBeReadIsReportedToo() async throws {
        try await withHarness { harness in
            var reported: [Int64] = []
            harness.service.onTextRead = { reported.append($0) }
            harness.recognizer.fails = true
            await harness.take()
            let id = try #require(harness.savedScreenshots.first?.id)
            #expect(reported == [id])
        }
    }

    @Test func textReadAgainAtLaunchIsNotReported() async throws {
        try await withHarness { harness in
            await harness.take()
            let id = try #require(harness.savedScreenshots.first?.id)
            try await harness.store.database.writer.write { db in
                try db.execute(sql: "UPDATE screenshot SET text = NULL, textStatus = 'pending' WHERE id = ?", arguments: [id])
            }
            var reported: [Int64] = []
            harness.service.onTextRead = { reported.append($0) }
            harness.service.start()
            await harness.service.idle()
            #expect(try harness.store.screenshot(id: id)?.textStatus == .done)
            #expect(reported.isEmpty)
        }
    }

    @Test func aScreenshotTakenOutsideARecordingIsReportedWithNoSession() async throws {
        try await withHarness { harness in
            var reported: [Int64] = []
            harness.service.onTextRead = { reported.append($0) }
            await harness.take()
            let id = try #require(reported.first)
            #expect(try harness.store.screenshot(id: id)?.sessionID == nil)
        }
    }
}
