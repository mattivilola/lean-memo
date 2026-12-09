// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// What a question is asked about.
public enum AskScope: Equatable, Sendable {
    case meeting(Int64)
    case allMeetings
}

/// A piece of a transcript that goes to the AI with a question: one paragraph of one meeting.
public struct TranscriptExcerpt: Equatable, Sendable {
    public var sessionID: Int64
    public var title: String
    public var startedAt: Date
    /// Where the paragraph starts, in milliseconds from the start of the recording.
    public var startMs: Int
    public var track: Segment.Track
    public var text: String

    public init(sessionID: Int64, title: String, startedAt: Date, startMs: Int, track: Segment.Track, text: String) {
        self.sessionID = sessionID
        self.title = title
        self.startedAt = startedAt
        self.startMs = startMs
        self.track = track
        self.text = text
    }
}

/// A place in a meeting that backs a statement of an answer.
public struct AskCitation: Equatable, Sendable, Hashable {
    public var sessionID: Int64
    public var title: String
    public var date: Date
    public var startMs: Int

    public init(sessionID: Int64, title: String, date: Date, startMs: Int) {
        self.sessionID = sessionID
        self.title = title
        self.date = date
        self.startMs = startMs
    }
}

/// One statement of an answer, with the places it rests on. A statement may have no citation.
public struct AskStatement: Equatable, Sendable {
    public var text: String
    public var citations: [AskCitation]

    public init(text: String, citations: [AskCitation]) {
        self.text = text
        self.citations = citations
    }
}
