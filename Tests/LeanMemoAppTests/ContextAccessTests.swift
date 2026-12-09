// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoUI
import Synchronization
import Testing
@testable import LeanMemo

/// A permission that the person answers when macOS asks: `answer` is what a request ends with.
private final class StubAccess: LocationProviding, CalendarReading {
    private struct State {
        var status = AccessStatus.notAsked
        var answer = AccessStatus.allowed
        var requests = 0
    }

    private let state = Mutex(State())

    var status: AccessStatus {
        get { state.withLock { $0.status } }
        set { state.withLock { $0.status = newValue } }
    }

    var answer: AccessStatus {
        get { state.withLock { $0.answer } }
        set { state.withLock { $0.answer = newValue } }
    }

    var requests: Int { state.withLock { $0.requests } }

    func requestAccess() async -> AccessStatus {
        state.withLock {
            $0.requests += 1
            // macOS asks only once: a permission that was refused stays refused.
            if $0.status == .notAsked { $0.status = $0.answer }
            return $0.status
        }
    }

    func locate() async throws -> RecordingPlace { throw CancellationError() }
    func events(from start: Date, to end: Date) async -> [CalendarEvent] { [] }
}

@MainActor
@Suite struct ContextAccessTests {
    private let defaultsName = "LeanMemoAppTests-\(UUID().uuidString)"
    private let settings: AppSettings
    private let location = StubAccess()
    private let calendar = StubAccess()

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        settings = AppSettings(defaults: defaults)
    }

    private func access() -> ContextAccess { ContextAccess(settings: settings, location: location, calendar: calendar) }

    @Test func asksForNothingAtLaunchAndReportsWhatMacOSSays() {
        location.status = .denied
        let access = access()
        #expect(access.location == .denied)
        #expect(access.calendar == .notAsked)
        #expect(location.requests == 0 && calendar.requests == 0)
        #expect(!settings.saveLocation && !settings.useCalendar)
    }

    @Test func turningLocationOnAsksOnceAndShowsTheAnswer() async {
        let access = access()
        await access.setSaveLocation(true)
        #expect(settings.saveLocation)
        #expect(location.requests == 1)
        #expect(access.location == .allowed)
        #expect(calendar.requests == 0)
    }

    @Test func turningCalendarOnAsksOnceAndShowsTheAnswer() async {
        calendar.answer = .allowed
        let access = access()
        await access.setUseCalendar(true)
        #expect(settings.useCalendar)
        #expect(calendar.requests == 1)
        #expect(access.calendar == .allowed)
        #expect(location.requests == 0)
    }

    @Test func aRefusalStaysRefusedWhileTheSwitchStaysOn() async {
        location.answer = .denied
        calendar.answer = .denied
        let access = access()
        await access.setSaveLocation(true)
        await access.setUseCalendar(true)
        #expect(access.location == .denied && access.calendar == .denied)
        #expect(settings.saveLocation && settings.useCalendar)
        // Turning it off and on again does not change the answer.
        await access.setSaveLocation(false)
        location.answer = .allowed
        await access.setSaveLocation(true)
        #expect(access.location == .denied)
    }

    @Test func turningASwitchOffAsksForNothing() async {
        settings.saveLocation = true
        settings.useCalendar = true
        let access = access()
        await access.setSaveLocation(false)
        await access.setUseCalendar(false)
        #expect(!settings.saveLocation && !settings.useCalendar)
        #expect(location.requests == 0 && calendar.requests == 0)
    }

    @Test func refreshPicksUpAChangeMadeInSystemSettings() {
        let access = access()
        #expect(access.location == .notAsked)
        location.status = .allowed
        calendar.status = .denied
        access.refresh()
        #expect(access.location == .allowed)
        #expect(access.calendar == .denied)
        #expect(location.requests == 0 && calendar.requests == 0)
    }
}
