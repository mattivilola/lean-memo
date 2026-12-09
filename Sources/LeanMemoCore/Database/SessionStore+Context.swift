// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

extension SessionStore {
    /// Saves where the recording was made. A failed lookup saves nothing, so the fields stay empty.
    public func savePlace(_ place: RecordingPlace, for sessionID: Int64) throws {
        try database.writer.write { db in
            try db.execute(
                sql: "UPDATE session SET latitude = ?, longitude = ?, placeName = ? WHERE id = ?",
                arguments: [place.latitude, place.longitude, place.name, sessionID])
        }
    }

    /// Saves the calendar event the recording was matched to, with the people invited, replacing an earlier one.
    /// The title of the session becomes the event's title only while it is still `automaticTitle`, so a title that was typed is kept.
    public func saveEvent(_ event: SessionEvent, for sessionID: Int64, automaticTitle: String) throws {
        try database.writer.write { db in
            try db.execute(
                sql: "UPDATE session SET eventTitle = ?, eventLocation = ? WHERE id = ?",
                arguments: [event.title, event.location, sessionID])
            try db.execute(sql: "DELETE FROM session_attendee WHERE sessionID = ?", arguments: [sessionID])
            for var attendee in event.attendees {
                attendee.id = nil
                attendee.sessionID = sessionID
                try attendee.insert(db)
            }
            if let title = event.title {
                try db.execute(
                    sql: "UPDATE session SET title = ? WHERE id = ? AND title = ?", arguments: [title, sessionID, automaticTitle])
            }
        }
    }

    /// The people invited to the event, in the order the calendar listed them.
    public func attendees(for sessionID: Int64) throws -> [SessionAttendee] {
        try database.writer.read { db in try Self.attendeeRequest(sessionID).fetchAll(db) }
    }

    public func observeAttendees(for sessionID: Int64) -> AsyncValueObservation<[SessionAttendee]> {
        ValueObservation
            .tracking { db in try Self.attendeeRequest(sessionID).fetchAll(db) }
            .values(in: database.writer)
    }

    private static func attendeeRequest(_ sessionID: Int64) -> QueryInterfaceRequest<SessionAttendee> {
        SessionAttendee.filter(Column("sessionID") == sessionID).order(Column("id"))
    }
}
