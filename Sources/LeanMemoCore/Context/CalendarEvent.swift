// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// One event of the person's calendars, as the system gives it.
public struct CalendarEvent: Equatable, Sendable {
    public struct Attendee: Equatable, Sendable {
        public var name: String
        public var email: String?
        public var isOrganizer: Bool
        /// The person using the Mac.
        public var isCurrentUser: Bool

        public init(name: String, email: String? = nil, isOrganizer: Bool = false, isCurrentUser: Bool = false) {
            self.name = name
            self.email = email
            self.isOrganizer = isOrganizer
            self.isCurrentUser = isCurrentUser
        }
    }

    public var title: String
    public var location: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    /// The person using the Mac has declined it.
    public var isDeclined: Bool
    public var attendees: [Attendee]

    public init(
        title: String, location: String? = nil, start: Date, end: Date, isAllDay: Bool = false, isDeclined: Bool = false,
        attendees: [Attendee] = []
    ) {
        self.title = title
        self.location = location
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.isDeclined = isDeclined
        self.attendees = attendees
    }

    var hasOtherAttendees: Bool { attendees.contains { !$0.isCurrentUser } }
}

/// Reads the person's calendars. The real implementation uses EventKit; tests use a stub.
public protocol CalendarReading: Sendable {
    /// Never shows a prompt.
    var status: AccessStatus { get }
    /// Asks macOS for full access to the calendar events. macOS prompts only the first time.
    func requestAccess() async -> AccessStatus
    /// The events of every calendar that overlap the time between `start` and `end`.
    func events(from start: Date, to end: Date) async -> [CalendarEvent]
}

/// Which calendar event a recording that starts now belongs to.
public enum CalendarMatch {
    /// An event counts when it started at most this long ago.
    public static let lookBehind: TimeInterval = 15 * 60
    /// An event counts when it starts within this long.
    public static let lookAhead: TimeInterval = 10 * 60

    /// The events that can be a recording started at `now`: not all-day, not declined, and started at most `lookBehind` ago,
    /// starting within `lookAhead`, or running now. Of those the one whose start is nearest to `now`; when two are equally near,
    /// the one that has other attendees; when that does not decide it, the one that starts first.
    public static func event(among events: [CalendarEvent], at now: Date) -> CalendarEvent? {
        events
            .filter { isCandidate($0, at: now) }
            .min { first, second in
                let (nearFirst, nearSecond) = (distance(of: first, to: now), distance(of: second, to: now))
                if nearFirst != nearSecond { return nearFirst < nearSecond }
                if first.hasOtherAttendees != second.hasOtherAttendees { return first.hasOtherAttendees }
                return first.start < second.start
            }
    }

    private static func isCandidate(_ event: CalendarEvent, at now: Date) -> Bool {
        guard !event.isAllDay, !event.isDeclined else { return false }
        let startedRecently = event.start <= now && now.timeIntervalSince(event.start) <= lookBehind
        let startsSoon = event.start > now && event.start.timeIntervalSince(now) <= lookAhead
        let isRunning = event.start <= now && event.end > now
        return startedRecently || startsSoon || isRunning
    }

    private static func distance(of event: CalendarEvent, to now: Date) -> TimeInterval {
        abs(event.start.timeIntervalSince(now))
    }
}

/// What a recording keeps of its calendar event.
public struct SessionEvent: Equatable, Sendable {
    /// Nil when the event has no title.
    public var title: String?
    public var location: String?
    /// The people invited, without the person using the Mac.
    public var attendees: [SessionAttendee]

    public init(title: String?, location: String?, attendees: [SessionAttendee]) {
        self.title = title
        self.location = location
        self.attendees = attendees
    }

    public init(_ event: CalendarEvent) {
        func text(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        title = text(event.title)
        location = text(event.location)
        attendees = event.attendees.compactMap { attendee in
            guard !attendee.isCurrentUser, let name = text(attendee.name) ?? text(attendee.email) else { return nil }
            return SessionAttendee(name: name, email: text(attendee.email), isOrganizer: attendee.isOrganizer)
        }
    }
}
