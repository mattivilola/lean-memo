// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

/// The few columns a list of sessions needs. Reading these instead of whole sessions keeps a long library cheap.
public struct SessionSummary: Decodable, FetchableRecord, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var kind: Session.Kind
    public var appName: String?
    public var title: String
    public var startedAt: Date
    public var endedAt: Date?
    public var status: Session.Status
    public var hasAudio: Bool
    public var transcriptStatus: Session.TranscriptStatus
    public var aiExcluded: Bool
    public var placeName: String?
    public var eventLocation: String?

    public init(
        id: Int64, kind: Session.Kind, appName: String?, title: String, startedAt: Date, endedAt: Date?, status: Session.Status,
        hasAudio: Bool, transcriptStatus: Session.TranscriptStatus, aiExcluded: Bool = false, placeName: String? = nil,
        eventLocation: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.appName = appName
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.hasAudio = hasAudio
        self.transcriptStatus = transcriptStatus
        self.aiExcluded = aiExcluded
        self.placeName = placeName
        self.eventLocation = eventLocation
    }

    /// Where the recording was made: the place the Mac was in, otherwise the place the calendar event names.
    public var place: String? { placeName ?? eventLocation }

    /// Nil while the session is being recorded.
    public var duration: TimeInterval? {
        endedAt.map { $0.timeIntervalSince(startedAt) }
    }

    static var request: QueryInterfaceRequest<SessionSummary> {
        Session
            .select(
                Column("id"), Column("kind"), Column("appName"), Column("title"), Column("startedAt"), Column("endedAt"),
                Column("status"), (Column("audioFile") != nil).forKey("hasAudio"), Column("transcriptStatus"), Column("aiExcluded"),
                Column("placeName"), Column("eventLocation")
            )
            .order(Column("startedAt").desc, Column("id").desc)
            .asRequest(of: SessionSummary.self)
    }
}
