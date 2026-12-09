// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Saves with a recording what the Mac and the calendar know about it when it starts: the place, and the title and people of the
/// calendar event. Nothing here can disturb the recording: a lookup that fails or takes too long saves nothing.
@MainActor
public final class SessionContext {
    /// How long a location is waited for.
    public static let locationTimeout: Duration = .seconds(20)

    private let settings: AppSettings
    private let location: any LocationProviding
    private let calendar: any CalendarReading
    private var store: SessionStore?
    private let now: @MainActor () -> Date
    private let locationTimeout: Duration
    private var tasks: [UUID: Task<Void, Never>] = [:]

    public init(
        store: SessionStore?, settings: AppSettings, location: any LocationProviding, calendar: any CalendarReading,
        now: @escaping @MainActor () -> Date, locationTimeout: Duration = SessionContext.locationTimeout
    ) {
        self.store = store
        self.settings = settings
        self.location = location
        self.calendar = calendar
        self.now = now
        self.locationTimeout = locationTimeout
    }

    /// Switches to another library, or to none when the storage location is unavailable.
    public func setStore(_ store: SessionStore?) {
        self.store = store
    }

    /// Looks up the context of a recording that has just started, in the background.
    public func begin(for session: Session) {
        let id = UUID()
        tasks[id] = Task { [self] in
            await gather(for: session)
            tasks[id] = nil
        }
    }

    /// Resolves when every lookup has finished.
    public func idle() async {
        while let task = tasks.values.first {
            await task.value
        }
    }

    /// `session` carries the title it was created with, which is the title that a calendar event may replace.
    func gather(for session: Session) async {
        guard let store, let id = session.id else { return }
        if settings.useCalendar, calendar.status == .allowed {
            let start = now()
            let events = await calendar.events(from: start.addingTimeInterval(-CalendarMatch.lookBehind), to: start.addingTimeInterval(CalendarMatch.lookAhead))
            if let event = CalendarMatch.event(among: events, at: start) {
                do {
                    try store.saveEvent(SessionEvent(event), for: id, automaticTitle: session.title)
                } catch {
                    AppLog.app.error("could not save the calendar event: \(String(describing: error), privacy: .public)")
                }
            }
        }
        if settings.saveLocation, location.status == .allowed, let place = await locate() {
            do {
                try store.savePlace(place, for: id)
            } catch {
                AppLog.app.error("could not save the place: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func locate() async -> RecordingPlace? {
        do {
            return try await withThrowingTaskGroup(of: RecordingPlace?.self) { [location, locationTimeout] group in
                group.addTask { try await location.locate() }
                group.addTask {
                    try await Task.sleep(for: locationTimeout)
                    return nil
                }
                defer { group.cancelAll() }
                return try await group.next() ?? nil
            }
        } catch {
            AppLog.app.error("could not find the place: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
