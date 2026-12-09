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

/// A screenshot of a meeting that goes to the AI with a question: what the AI wrote about it, or the text recognised in it.
public struct ScreenshotExcerpt: Equatable, Sendable {
    public var sessionID: Int64
    public var screenshotID: Int64
    public var title: String
    public var startedAt: Date
    /// Where the picture was taken, in milliseconds from the start of the recording.
    public var offsetMs: Int
    /// Nil when the picture has no description.
    public var kind: ScreenshotKind?
    public var screenshotTitle: String?
    public var text: String

    public init(
        sessionID: Int64, screenshotID: Int64, title: String, startedAt: Date, offsetMs: Int, kind: ScreenshotKind?,
        screenshotTitle: String?, text: String
    ) {
        self.sessionID = sessionID
        self.screenshotID = screenshotID
        self.title = title
        self.startedAt = startedAt
        self.offsetMs = offsetMs
        self.kind = kind
        self.screenshotTitle = screenshotTitle
        self.text = text
    }
}

/// A place in a meeting that backs a statement of an answer: a paragraph of the transcript, or a screenshot.
public struct AskCitation: Equatable, Sendable, Hashable {
    public var sessionID: Int64
    public var title: String
    public var date: Date
    /// Where the paragraph starts, or where the screenshot was taken, in milliseconds from the start of the recording.
    public var startMs: Int
    /// The screenshot the statement rests on; nil when it rests on a paragraph.
    public var screenshotID: Int64?

    public init(sessionID: Int64, title: String, date: Date, startMs: Int, screenshotID: Int64? = nil) {
        self.sessionID = sessionID
        self.title = title
        self.date = date
        self.startMs = startMs
        self.screenshotID = screenshotID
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
