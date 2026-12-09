// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization
import Testing
@testable import LeanMemoCore

private final class StubLocation: LocationProviding {
    enum Behaviour: Sendable { case finds(RecordingPlace), fails, hangs }

    private struct State {
        var status = AccessStatus.allowed
        var behaviour = Behaviour.finds(RecordingPlace(latitude: 39.4699, longitude: -0.3763, name: "Valencia, Spain"))
        var accessRequests = 0
        var locates = 0
    }

    private let state = Mutex(State())

    var status: AccessStatus {
        get { state.withLock { $0.status } }
        set { state.withLock { $0.status = newValue } }
    }

    var behaviour: Behaviour {
        get { state.withLock { $0.behaviour } }
        set { state.withLock { $0.behaviour = newValue } }
    }

    var accessRequests: Int { state.withLock { $0.accessRequests } }
    var locates: Int { state.withLock { $0.locates } }

    func requestAccess() async -> AccessStatus {
        state.withLock { $0.accessRequests += 1 }
        return status
    }

    func locate() async throws -> RecordingPlace {
        let behaviour = state.withLock { state -> Behaviour in
            state.locates += 1
            return state.behaviour
        }
        switch behaviour {
        case .finds(let place): return place
        case .fails: throw FakeCaptureError()
        case .hangs:
            try await Task.sleep(for: .seconds(3_600))
            throw FakeCaptureError()
        }
    }
}

private final class StubCalendar: CalendarReading {
    private struct State {
        var status = AccessStatus.allowed
        var events: [CalendarEvent] = []
        var ranges: [(Date, Date)] = []
        var accessRequests = 0
    }

    private let state = Mutex(State())

    var status: AccessStatus {
        get { state.withLock { $0.status } }
        set { state.withLock { $0.status = newValue } }
    }

    var events: [CalendarEvent] {
        get { state.withLock { $0.events } }
        set { state.withLock { $0.events = newValue } }
    }

    var ranges: [(Date, Date)] { state.withLock { $0.ranges } }
    var accessRequests: Int { state.withLock { $0.accessRequests } }

    func requestAccess() async -> AccessStatus {
        state.withLock { $0.accessRequests += 1 }
        return status
    }

    func events(from start: Date, to end: Date) async -> [CalendarEvent] {
        state.withLock {
            $0.ranges.append((start, end))
            return $0.events
        }
    }
}

@MainActor
private final class Harness {
    let root: URL
    let store: SessionStore
    let settings: AppSettings
    let location = StubLocation()
    let calendar = StubCalendar()
    private let defaultsName = "LeanMemoTests-\(UUID().uuidString)"
    private(set) var context: SessionContext!

    init(timeout: Duration = .seconds(20)) throws {
        root = try makeTemporaryDirectory()
        store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        guard let defaults = UserDefaults(suiteName: defaultsName) else { throw FakeCaptureError() }
        settings = AppSettings(defaults: defaults)
        context = SessionContext(store: store, settings: settings, location: location, calendar: calendar, now: { date(3_600) }, locationTimeout: timeout)
    }

    func cleanUp() {
        UserDefaults(suiteName: defaultsName)?.removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: root)
    }

    func makeSession(title: String = "Zoom") throws -> Session {
        try store.createSession(kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: date(3_600), calendar: utcCalendar)
    }

    func stored(_ session: Session) throws -> Session {
        let id = try #require(session.id)
        return try #require(try store.session(id: id))
    }
}

@MainActor
@Suite struct SessionContextTests {
    private func withHarness(timeout: Duration = .seconds(20), _ body: (Harness) async throws -> Void) async throws {
        let harness = try Harness(timeout: timeout)
        defer { harness.cleanUp() }
        try await body(harness)
    }

    private func meeting(
        _ title: String = "Weekly planning", startingIn seconds: TimeInterval = 0, others: [CalendarEvent.Attendee] = [
            .init(name: "Anna Virtanen", email: "anna@example.com", isOrganizer: true), .init(name: "Jorge Ruiz")
        ]
    ) -> CalendarEvent {
        CalendarEvent(
            title: title, location: "Room 4", start: date(3_600 + seconds), end: date(3_600 + seconds + 1_800),
            attendees: [.init(name: "Me", email: "me@example.com", isCurrentUser: true)] + others)
    }

    // MARK: Location

    @Test func theSwitchedOnPlaceIsSavedWithTheSession() async throws {
        try await withHarness { harness in
            harness.settings.saveLocation = true
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(stored.latitude == 39.4699 && stored.longitude == -0.3763)
            #expect(stored.placeName == "Valencia, Spain")
            #expect(harness.location.accessRequests == 0)
        }
    }

    @Test func nothingIsAskedWhenLocationIsOff() async throws {
        try await withHarness { harness in
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            #expect(harness.location.locates == 0 && harness.location.accessRequests == 0)
            #expect(try harness.stored(session).latitude == nil)
        }
    }

    @Test func aPlaceIsNotLookedUpWithoutPermission() async throws {
        try await withHarness { harness in
            harness.settings.saveLocation = true
            for status in [AccessStatus.denied, .notAsked] {
                harness.location.status = status
                let session = try harness.makeSession(title: "Zoom \(status)")
                await harness.context.gather(for: session)
                let stored = try harness.stored(session)
                #expect(stored.latitude == nil && stored.placeName == nil)
            }
            #expect(harness.location.locates == 0 && harness.location.accessRequests == 0)
        }
    }

    @Test func aFailedLookupLeavesTheFieldsEmpty() async throws {
        try await withHarness { harness in
            harness.settings.saveLocation = true
            harness.location.behaviour = .fails
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(harness.location.locates == 1)
            #expect(stored.latitude == nil && stored.longitude == nil && stored.placeName == nil)
        }
    }

    @Test func aLookupThatTakesTooLongLeavesTheFieldsEmpty() async throws {
        try await withHarness(timeout: .milliseconds(50)) { harness in
            harness.settings.saveLocation = true
            harness.location.behaviour = .hangs
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(stored.latitude == nil && stored.placeName == nil)
        }
    }

    @Test func theLocationIsWaitedForTwentySeconds() {
        #expect(SessionContext.locationTimeout == .seconds(20))
    }

    @Test func aPlaceWithoutANameIsStillSaved() async throws {
        try await withHarness { harness in
            harness.settings.saveLocation = true
            harness.location.behaviour = .finds(RecordingPlace(latitude: 1, longitude: 2, name: nil))
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(stored.latitude == 1 && stored.longitude == 2 && stored.placeName == nil)
        }
    }

    // MARK: Calendar

    @Test func theCalendarEventIsSavedWithTheSession() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(stored.eventTitle == "Weekly planning" && stored.eventLocation == "Room 4")
            let attendees = try harness.store.attendees(for: #require(session.id))
            #expect(attendees.map(\.name) == ["Anna Virtanen", "Jorge Ruiz"])
            #expect(attendees.map(\.email) == ["anna@example.com", nil])
            #expect(attendees.map(\.isOrganizer) == [true, false])
        }
    }

    @Test func theUserThemselfIsNotAnAttendee() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let names = try harness.store.attendees(for: #require(session.id)).map(\.name)
            #expect(!names.contains("Me"))
        }
    }

    @Test func theAutomaticTitleBecomesTheEventsTitle() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            #expect(try harness.stored(session).title == "Weekly planning")
        }
    }

    @Test func aTitleThePersonTypedIsNeverReplaced() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession()
            try harness.store.renameSession(id: #require(session.id), title: "Budget talk")
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(stored.title == "Budget talk" && stored.eventTitle == "Weekly planning")
        }
    }

    @Test func aNotesAutomaticTitleBecomesTheEventsTitleToo() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession(title: "Note")
            await harness.context.gather(for: session)
            #expect(try harness.stored(session).title == "Weekly planning")
        }
    }

    @Test func theCalendarIsAskedAboutTheTimeAroundTheStart() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            await harness.context.gather(for: try harness.makeSession())
            let range = try #require(harness.calendar.ranges.first)
            #expect(range.0 == date(3_600 - 15 * 60) && range.1 == date(3_600 + 10 * 60))
        }
    }

    @Test func nothingIsReadWhenTheCalendarIsOff() async throws {
        try await withHarness { harness in
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            #expect(harness.calendar.ranges.isEmpty && harness.calendar.accessRequests == 0)
            #expect(try harness.stored(session).eventTitle == nil)
        }
    }

    @Test func nothingIsReadWithoutCalendarAccess() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.calendar.events = [meeting()]
            for status in [AccessStatus.denied, .notAsked] {
                harness.calendar.status = status
                let session = try harness.makeSession(title: "Zoom \(status)")
                await harness.context.gather(for: session)
                #expect(try harness.stored(session).eventTitle == nil)
            }
            #expect(harness.calendar.ranges.isEmpty && harness.calendar.accessRequests == 0)
        }
    }

    @Test func noMatchingEventSavesNothing() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.calendar.events = [meeting(startingIn: 3_600)]
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(stored.eventTitle == nil && stored.title == "Zoom")
            let id = try #require(session.id)
            #expect(try harness.store.attendees(for: id).isEmpty)
        }
    }

    // MARK: Both

    @Test func bothAreSavedInTheBackground() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.settings.saveLocation = true
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession()
            harness.context.begin(for: session)
            await harness.context.idle()
            let stored = try harness.stored(session)
            #expect(stored.eventTitle == "Weekly planning" && stored.placeName == "Valencia, Spain")
        }
    }

    @Test func aFailedLocationDoesNotKeepTheCalendarEventFromBeingSaved() async throws {
        try await withHarness { harness in
            harness.settings.useCalendar = true
            harness.settings.saveLocation = true
            harness.location.behaviour = .fails
            harness.calendar.events = [meeting()]
            let session = try harness.makeSession()
            await harness.context.gather(for: session)
            let stored = try harness.stored(session)
            #expect(stored.eventTitle == "Weekly planning" && stored.placeName == nil)
        }
    }
}

@Suite struct CalendarMatchTests {
    private let now = date(3_600)

    private func event(
        _ title: String, start: TimeInterval, length: TimeInterval = 1_800, allDay: Bool = false, declined: Bool = false,
        attendees: [CalendarEvent.Attendee] = []
    ) -> CalendarEvent {
        CalendarEvent(
            title: title, start: now.addingTimeInterval(start), end: now.addingTimeInterval(start + length), isAllDay: allDay, isDeclined: declined,
            attendees: attendees)
    }

    private func pick(_ events: [CalendarEvent]) -> String? {
        CalendarMatch.event(among: events, at: now)?.title
    }

    private let guest = CalendarEvent.Attendee(name: "Anna")
    private let me = CalendarEvent.Attendee(name: "Me", isCurrentUser: true)

    @Test func noEventsGiveNoMatch() {
        #expect(pick([]) == nil)
    }

    @Test func anEventThatStartsNowIsAMatch() {
        #expect(pick([event("Now", start: 0)]) == "Now")
    }

    @Test func anEventThatStartedAtMostFifteenMinutesAgoIsAMatch() {
        #expect(pick([event("Late", start: -15 * 60)]) == "Late")
        #expect(pick([event("Later", start: -15 * 60 - 1, length: 600)]) == nil)
    }

    @Test func anEventThatStartedMoreThanFifteenMinutesAgoIsAMatchWhileItRuns() {
        #expect(pick([event("Long", start: -45 * 60, length: 3 * 3_600)]) == "Long")
        #expect(pick([event("Over", start: -45 * 60, length: 30 * 60)]) == nil)
    }

    @Test func anEventThatStartsWithinTenMinutesIsAMatch() {
        #expect(pick([event("Soon", start: 10 * 60)]) == "Soon")
        #expect(pick([event("Not yet", start: 10 * 60 + 1)]) == nil)
    }

    @Test func anAllDayEventIsNeverAMatch() {
        #expect(pick([event("Holiday", start: -3_600, length: 86_400, allDay: true)]) == nil)
    }

    @Test func anEventTheUserDeclinedIsNeverAMatch() {
        #expect(pick([event("Declined", start: 0, declined: true)]) == nil)
        #expect(pick([event("Declined", start: 0, declined: true), event("Other", start: 8 * 60)]) == "Other")
    }

    @Test func theEventWhoseStartIsNearestWins() {
        #expect(pick([event("Far", start: -12 * 60), event("Near", start: 2 * 60), event("Farther", start: 9 * 60)]) == "Near")
        #expect(pick([event("Running", start: -40 * 60, length: 3 * 3_600), event("Starting", start: 3 * 60)]) == "Starting")
    }

    @Test func aRunningEventWinsWhenNothingStartsCloser() {
        #expect(pick([event("Running", start: -40 * 60, length: 3 * 3_600), event("Soon", start: 9 * 60)]) == "Soon")
        #expect(pick([event("Running", start: -20 * 60, length: 3 * 3_600), event("Soon", start: 9 * 60)]) == "Soon")
        #expect(pick([event("Running", start: -5 * 60, length: 3 * 3_600), event("Soon", start: 9 * 60)]) == "Running")
    }

    @Test func whenTwoAreEquallyNearTheOneWithOtherAttendeesWins() {
        let alone = event("Alone", start: -5 * 60)
        let together = event("Together", start: 5 * 60, attendees: [me, guest])
        #expect(pick([alone, together]) == "Together")
        #expect(pick([together, alone]) == "Together")
    }

    @Test func theUserAloneIsNotOtherAttendees() {
        let onlyMe = event("Only me", start: -5 * 60, attendees: [me])
        let together = event("Together", start: 5 * 60, attendees: [guest])
        #expect(pick([onlyMe, together]) == "Together")
    }

    @Test func whenNothingElseDecidesItTheEarlierStartWins() {
        #expect(pick([event("Later", start: 5 * 60), event("Earlier", start: -5 * 60)]) == "Earlier")
        #expect(pick([event("Earlier", start: -5 * 60), event("Later", start: 5 * 60)]) == "Earlier")
    }

    @Test func nearerBeatsHavingAttendees() {
        #expect(pick([event("Near", start: 60), event("Together", start: 4 * 60, attendees: [guest])]) == "Near")
    }

    @Test func theEventKeepsOnlyWhatIsWorthKeeping() {
        let kept = SessionEvent(
            CalendarEvent(
                title: "  Planning  ", location: "   ", start: now, end: now, attendees: [
                    me, .init(name: "  Anna Virtanen ", email: " anna@example.com ", isOrganizer: true), .init(name: "", email: "x@example.com"),
                    .init(name: " ", email: nil),
                ]))
        #expect(kept.title == "Planning" && kept.location == nil)
        #expect(kept.attendees.map(\.name) == ["Anna Virtanen", "x@example.com"])
        #expect(kept.attendees.map(\.email) == ["anna@example.com", "x@example.com"])
        #expect(kept.attendees.map(\.isOrganizer) == [true, false])
        #expect(SessionEvent(CalendarEvent(title: "", start: now, end: now)).title == nil)
    }
}
