// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

public struct Session: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case meeting, note }
    public enum Status: String, Codable, Sendable { case recording, done, interrupted }
    public enum TranscriptStatus: String, Codable, Sendable { case none, pending, running, done, failed }

    public static let databaseTableName = "session"

    public var id: Int64?
    public var kind: Kind
    public var appID: String?
    public var appName: String?
    public var title: String
    /// True while the title is the one Lean Memo gave the recording, so that the calendar's title or the AI's may replace it.
    /// It ends when the person renames the recording and when either of those titles is taken.
    public var titleIsAutomatic: Bool = true
    public var startedAt: Date
    public var endedAt: Date?
    public var status: Status
    public var folderPath: String
    public var audioFile: String?
    public var consentLineCopied: Bool
    public var transcriptStatus: TranscriptStatus = .none
    public var transcriptLanguage: String?
    public var transcriptModel: String?
    /// True when the meeting is kept from the AI: no notes are written for it and it is not part of an answer.
    public var aiExcluded: Bool = false
    /// Where the Mac was when the recording started, when the person has asked for it to be saved.
    public var latitude: Double?
    public var longitude: Double?
    public var placeName: String?
    /// The calendar event the recording was matched to, when the person has asked for it to be used.
    public var eventTitle: String?
    public var eventLocation: String?

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// Queues the transcript when there is audio to transcribe.
    mutating func awaitTranscription() {
        if audioFile != nil { transcriptStatus = .pending }
    }
}

/// A person invited to the calendar event a recording was matched to. The person using the Mac is not listed.
public struct SessionAttendee: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public static let databaseTableName = "session_attendee"

    public var id: Int64?
    public var sessionID: Int64
    public var name: String
    public var email: String?
    public var isOrganizer: Bool

    public init(id: Int64? = nil, sessionID: Int64 = 0, name: String, email: String?, isOrganizer: Bool) {
        self.id = id
        self.sessionID = sessionID
        self.name = name
        self.email = email
        self.isOrganizer = isOrganizer
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public struct SessionMarker: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case pause, mute }

    public static let databaseTableName = "session_marker"

    public var id: Int64?
    public var sessionID: Int64
    public var kind: Kind
    public var startMs: Int
    public var endMs: Int?

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// One piece of transcribed speech. Times are milliseconds from the start of the audio file.
public struct Segment: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    /// The two sides of a recording: the user's microphone (left channel) and what the Mac plays (right channel).
    public enum Track: String, Codable, Sendable, CaseIterable { case microphone, system }

    public static let databaseTableName = "segment"

    public var id: Int64?
    public var sessionID: Int64
    public var track: Track
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var language: String?

    public init(id: Int64? = nil, sessionID: Int64, track: Track, startMs: Int, endMs: Int, text: String, language: String?) {
        self.id = id
        self.sessionID = sessionID
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.language = language
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public struct Exclusion: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case app }

    public static let databaseTableName = "exclusion"

    public var id: Int64?
    public var kind: Kind
    public var pattern: String

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A picture of a screen, saved as a file in the library. `relativePath` is relative to the storage root.
public struct Screenshot: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public enum TextStatus: String, Codable, Sendable { case pending, done, failed }
    /// Why the picture was taken: the person asked (`manual`), or Lean Memo took it when the recording started, at an
    /// interval or when the screen changed.
    public enum Origin: String, Codable, Sendable { case manual, start, timed, change }

    public static let databaseTableName = "screenshot"

    public var id: Int64?
    /// The session that was being recorded when the picture was taken.
    public var sessionID: Int64?
    public var takenAt: Date
    /// Milliseconds from the start of the session, so the picture can be placed on its timeline.
    public var offsetMs: Int?
    public var relativePath: String
    public var width: Int
    public var height: Int
    public var displayName: String
    /// The text recognised in the picture; nil until `textStatus` is done.
    public var text: String?
    public var textStatus: TextStatus
    public var origin: Origin = .manual
    /// What the AI wrote about the picture; nil until it was described.
    public var description: ScreenshotDescription?
    /// `description` as one plain text, for search.
    public var descriptionText: String?
    public var descriptionModel: String?
    public var descriptionHost: String?
    public var descriptionIsLocal: Bool?
    public var describedAt: Date?

    /// Which model, on which server, wrote the description; nil while there is none.
    public var descriptionSource: AISource? {
        guard let descriptionModel, let descriptionHost, let descriptionIsLocal else { return nil }
        return AISource(model: descriptionModel, host: descriptionHost, isLocal: descriptionIsLocal)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

extension Screenshot {
    /// How many characters of the recognised text go to the AI.
    public static let maxPromptTextLength = 2_000

    /// What the AI is told about the picture: the description of it, or without one the recognised text, cut short. Empty when
    /// the picture has neither.
    public var textForAI: String {
        if let described = description?.description.trimmingCharacters(in: .whitespacesAndNewlines), !described.isEmpty { return described }
        return String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxPromptTextLength))
    }
}
