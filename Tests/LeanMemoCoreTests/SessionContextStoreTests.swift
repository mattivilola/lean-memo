// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB
import Testing
@testable import LeanMemoCore

@Suite struct SessionContextStoreTests {
    private func withStore(_ body: (SessionStore) throws -> Void) throws {
        try withTemporaryDirectory { root in
            try body(SessionStore(database: AppDatabase.inMemory(), storage: StorageLocation(root: root)))
        }
    }

    private func makeSession(in store: SessionStore, title: String = "Zoom") throws -> Int64 {
        let session = try store.createSession(kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: date(), calendar: utcCalendar)
        return try #require(session.id)
    }

    private let anna = SessionAttendee(name: "Anna Virtanen", email: "anna@example.com", isOrganizer: true)
    private let jorge = SessionAttendee(name: "Jorge Ruiz", email: nil, isOrganizer: false)

    // MARK: Migration

    @Test func migrationFromV4KeepsDataAndAddsTheContext() throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try AppDatabase.migrator.migrate(queue, upTo: "v4")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath)
                    VALUES ('note', 'Old', '2026-12-08 14:00:00.000', 'done', 'Sessions/old')
                    """)
            try db.execute(
                sql: """
                    INSERT INTO screenshot (sessionID, takenAt, relativePath, width, height, displayName)
                    VALUES (1, '2026-12-08 14:01:00.000', 'Sessions/old/screenshot.heic', 100, 50, 'Display')
                    """)
        }
        let database = try AppDatabase(writer: queue)
        try database.writer.read { db in
            let session = try #require(try Session.fetchOne(db))
            #expect(session.title == "Old")
            #expect(session.latitude == nil && session.longitude == nil && session.placeName == nil)
            #expect(session.eventTitle == nil && session.eventLocation == nil)
            #expect(try SessionAttendee.fetchCount(db) == 0)
            let screenshot = try #require(try Screenshot.fetchOne(db))
            #expect(screenshot.origin == .manual)
        }
    }

    @Test func aFreshDatabaseHasTheSameColumns() throws {
        let database = try AppDatabase.inMemory()
        try database.writer.read { db in
            let session = try db.columns(in: "session").map(\.name)
            for name in ["latitude", "longitude", "placeName", "eventTitle", "eventLocation"] { #expect(session.contains(name), "\(name)") }
            #expect(try db.columns(in: "session_attendee").map(\.name) == ["id", "sessionID", "name", "email", "isOrganizer"])
            #expect(try db.columns(in: "screenshot").map(\.name).contains("origin"))
        }
    }

    // MARK: Place

    @Test func aPlaceIsSavedWithTheSession() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.savePlace(RecordingPlace(latitude: 39.4699, longitude: -0.3763, name: "Valencia, Spain"), for: id)
            let session = try #require(try store.session(id: id))
            #expect(session.latitude == 39.4699 && session.longitude == -0.3763)
            #expect(session.placeName == "Valencia, Spain")
        }
    }

    @Test func aPlaceWithoutANameKeepsTheCoordinates() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.savePlace(RecordingPlace(latitude: 1, longitude: 2, name: nil), for: id)
            let session = try #require(try store.session(id: id))
            #expect(session.latitude == 1 && session.longitude == 2 && session.placeName == nil)
        }
    }

    // MARK: Event

    @Test func anEventIsSavedWithItsAttendeesInOrder() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveEvent(SessionEvent(title: "Weekly planning", location: "Room 4", attendees: [anna, jorge]), for: id)
            let session = try #require(try store.session(id: id))
            #expect(session.eventTitle == "Weekly planning" && session.eventLocation == "Room 4")
            let attendees = try store.attendees(for: id)
            #expect(attendees.map(\.name) == ["Anna Virtanen", "Jorge Ruiz"])
            #expect(attendees.map(\.email) == ["anna@example.com", nil])
            #expect(attendees.map(\.isOrganizer) == [true, false])
            #expect(attendees.allSatisfy { $0.sessionID == id })
        }
    }

    @Test func theTitleBecomesTheEventsTitleWhileItIsTheAutomaticOne() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveEvent(SessionEvent(title: "Weekly planning", location: nil, attendees: []), for: id)
            #expect(try store.session(id: id)?.title == "Weekly planning")
        }
    }

    @Test func aTitleThePersonTypedIsKept() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.renameSession(id: id, title: "My own title")
            try store.saveEvent(SessionEvent(title: "Weekly planning", location: nil, attendees: []), for: id)
            let session = try #require(try store.session(id: id))
            #expect(session.title == "My own title")
            #expect(session.eventTitle == "Weekly planning")
        }
    }

    @Test func anEventWithoutATitleLeavesTheTitleAlone() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveEvent(SessionEvent(title: nil, location: "Room 4", attendees: [anna]), for: id)
            let session = try #require(try store.session(id: id))
            #expect(session.title == "Zoom" && session.eventTitle == nil && session.eventLocation == "Room 4")
        }
    }

    @Test func savingAnEventAgainReplacesTheAttendees() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveEvent(SessionEvent(title: "A", location: nil, attendees: [anna, jorge]), for: id)
            try store.saveEvent(SessionEvent(title: "B", location: nil, attendees: [jorge]), for: id)
            #expect(try store.attendees(for: id).map(\.name) == ["Jorge Ruiz"])
        }
    }

    @Test func attendeesBelongToTheirSessionAndGoWithIt() throws {
        try withStore { store in
            let first = try makeSession(in: store)
            let second = try makeSession(in: store, title: "Teams")
            try store.saveEvent(SessionEvent(title: nil, location: nil, attendees: [anna]), for: first)
            try store.saveEvent(SessionEvent(title: nil, location: nil, attendees: [jorge]), for: second)
            try store.deleteSession(id: first)
            #expect(try store.attendees(for: first).isEmpty)
            #expect(try store.attendees(for: second).map(\.name) == ["Jorge Ruiz"])
            let remaining = try store.database.writer.read { db in try SessionAttendee.fetchCount(db) }
            #expect(remaining == 1)
        }
    }

    // MARK: Automatic title

    @Test func aSessionStartsWithAnAutomaticTitle() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            #expect(try store.session(id: id)?.titleIsAutomatic == true)
        }
    }

    @Test func theCalendarsTitleEndsTheAutomaticTitleEvenWhenItEqualsTheOldOne() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveEvent(SessionEvent(title: "Zoom", location: nil, attendees: []), for: id)
            #expect(try store.session(id: id)?.titleIsAutomatic == false)
        }
    }

    @Test func aRenamedTitleIsNeverTheAutomaticOneEvenWhenItLooksLikeIt() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.renameSession(id: id, title: "Zoom")
            #expect(try store.session(id: id)?.titleIsAutomatic == false)
            try store.saveEvent(SessionEvent(title: "Weekly planning", location: nil, attendees: []), for: id)
            #expect(try store.session(id: id)?.title == "Zoom")
        }
    }

    @Test func theTitleTheAIWroteReplacesTheAutomaticOne() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveAITitle("  Launch checklist  ", for: id)
            let session = try #require(try store.session(id: id))
            #expect(session.title == "Launch checklist" && !session.titleIsAutomatic)
        }
    }

    @Test func theAITitleIsTakenOnceSoWritingAgainDoesNotRenameAgain() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveAITitle("First", for: id)
            try store.saveAITitle("Second", for: id)
            #expect(try store.session(id: id)?.title == "First")
        }
    }

    @Test func aTitleFromTheCalendarIsNotReplacedByTheAI() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveEvent(SessionEvent(title: "Weekly planning", location: nil, attendees: []), for: id)
            try store.saveAITitle("Something else", for: id)
            #expect(try store.session(id: id)?.title == "Weekly planning")
        }
    }

    @Test func aTitleThePersonTypedIsNotReplacedByTheAI() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.renameSession(id: id, title: "My own title")
            try store.saveAITitle("Something else", for: id)
            #expect(try store.session(id: id)?.title == "My own title")
        }
    }

    @Test func anEmptyAITitleChangesNothing() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveAITitle("   ", for: id)
            let session = try #require(try store.session(id: id))
            #expect(session.title == "Zoom" && session.titleIsAutomatic)
        }
    }

    @Test func aTitleTheAITookCanStillBeRenamed() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            try store.saveAITitle("From the AI", for: id)
            try store.renameSession(id: id, title: "Mine")
            #expect(try store.session(id: id)?.title == "Mine")
        }
    }

    @Test func existingSessionsKeepTheirTitleWhenTheDatabaseIsMigrated() throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try AppDatabase.migrator.migrate(queue, upTo: "v6")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO session (kind, title, startedAt, status, folderPath)
                    VALUES ('meeting', 'Zoom', '2026-12-08 14:00:00.000', 'done', 'Sessions/old')
                    """)
        }
        let database = try AppDatabase(writer: queue)
        let store = SessionStore(database: database, storage: StorageLocation(root: FileManager.default.temporaryDirectory))
        #expect(try store.session(id: 1)?.titleIsAutomatic == false)
        try store.saveEvent(SessionEvent(title: "Weekly planning", location: nil, attendees: []), for: 1)
        #expect(try store.session(id: 1)?.title == "Zoom")
    }

    // MARK: Summary

    @Test func theSummaryCarriesThePlaceAndTheEventsPlace() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            #expect(try store.sessionSummaries().first?.place == nil)
            try store.saveEvent(SessionEvent(title: nil, location: "Room 4", attendees: []), for: id)
            #expect(try store.sessionSummaries().first?.place == "Room 4")
            try store.savePlace(RecordingPlace(latitude: 1, longitude: 2, name: "Valencia, Spain"), for: id)
            let summary = try #require(try store.sessionSummaries().first)
            #expect(summary.placeName == "Valencia, Spain" && summary.eventLocation == "Room 4")
            #expect(summary.place == "Valencia, Spain")
        }
    }

    // MARK: Screenshot origin

    @Test func aScreenshotKeepsItsOrigin() throws {
        try withStore { store in
            let id = try makeSession(in: store)
            for (index, origin) in [Screenshot.Origin.manual, .start, .timed, .change].enumerated() {
                try store.insertScreenshot(
                    Screenshot(
                        sessionID: id, takenAt: date(TimeInterval(index)), offsetMs: index, relativePath: "s\(index).heic", width: 10, height: 10,
                        displayName: "Display", text: nil, textStatus: .pending, origin: origin))
            }
            #expect(try store.screenshots(for: id).map(\.origin) == [.manual, .start, .timed, .change])
        }
    }

    @Test func aScreenshotIsManualUnlessSaidOtherwise() {
        let screenshot = Screenshot(
            sessionID: nil, takenAt: date(), offsetMs: nil, relativePath: "a.heic", width: 1, height: 1, displayName: "D", text: nil,
            textStatus: .pending)
        #expect(screenshot.origin == .manual)
    }
}
