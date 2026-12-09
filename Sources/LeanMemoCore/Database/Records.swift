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

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// Queues the transcript when there is audio to transcribe.
    mutating func awaitTranscription() {
        if audioFile != nil { transcriptStatus = .pending }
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

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
