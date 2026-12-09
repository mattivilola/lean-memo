// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import EventKit
import Foundation
import LeanMemoCore

/// Reads the calendar events of this Mac with EventKit. Nothing leaves the Mac.
struct SystemCalendar: CalendarReading {
    var status: AccessStatus {
        Self.access(EKEventStore.authorizationStatus(for: .event))
    }

    func requestAccess() async -> AccessStatus {
        guard status == .notAsked else { return status }
        _ = try? await EKEventStore().requestFullAccessToEvents()
        return status
    }

    func events(from start: Date, to end: Date) async -> [CalendarEvent] {
        let store = EKEventStore()
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).map(Self.event)
    }

    private static func access(_ status: EKAuthorizationStatus) -> AccessStatus {
        switch status {
        case .fullAccess: .allowed
        case .notDetermined: .notAsked
        // Write-only access cannot read events, so it is as good as a refusal.
        default: .denied
        }
    }

    private static func event(_ event: EKEvent) -> CalendarEvent {
        let organizer = event.organizer?.url
        return CalendarEvent(
            title: event.title ?? "", location: event.location, start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
            isDeclined: event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false,
            attendees: (event.attendees ?? []).map { participant in
                CalendarEvent.Attendee(
                    name: participant.name ?? "", email: participant.url.scheme == "mailto" ? participant.url.path : nil,
                    isOrganizer: participant.url == organizer, isCurrentUser: participant.isCurrentUser)
            })
    }
}
