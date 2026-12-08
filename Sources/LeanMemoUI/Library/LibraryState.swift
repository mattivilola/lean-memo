// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// The sessions of one calendar day, newest first.
public struct LibrarySection: Identifiable, Equatable, Sendable {
    /// The start of the day.
    public var id: Date
    public var rows: [SessionSummary]

    public init(id: Date, rows: [SessionSummary]) {
        self.id = id
        self.rows = rows
    }

    /// Groups `rows`, which must be newest first, by day. A non-empty `filter` keeps the sessions whose title contains it,
    /// ignoring case and diacritics. One pass, and the calendar is asked only when a row falls outside the day before it.
    public static func make(rows: [SessionSummary], filter: String, calendar: Calendar) -> [LibrarySection] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        var sections: [LibrarySection] = []
        var dayStart = Date.distantFuture
        var dayEnd = Date.distantPast
        for row in rows {
            if !query.isEmpty, row.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) == nil { continue }
            if row.startedAt >= dayStart, row.startedAt < dayEnd {
                sections[sections.count - 1].rows.append(row)
                continue
            }
            dayStart = calendar.startOfDay(for: row.startedAt)
            dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            sections.append(LibrarySection(id: dayStart, rows: [row]))
        }
        return sections
    }
}

/// What the detail column shows in place of the transcript, or the transcript itself.
public enum TranscriptState: Equatable, Sendable {
    case recording
    /// Queued, or waiting for the speech model to be ready.
    case waiting
    /// `progress` is from 0 to 1, or nil when it is not known.
    case transcribing(progress: Double?)
    case failed
    case noSpeech
    /// No transcript was made, for example for a recording from before transcripts existed.
    case notTranscribed
    case ready([TranscriptParagraph])

    public init(session: SessionSummary, segments: [Segment], progress: Double?) {
        if session.status == .recording {
            self = .recording
            return
        }
        switch session.transcriptStatus {
        case .none: self = .notTranscribed
        case .pending: self = .waiting
        case .running: self = .transcribing(progress: progress.map { min(max($0, 0), 1) })
        case .failed: self = .failed
        case .done:
            let paragraphs = TranscriptParagraph.merging(segments)
            self = paragraphs.isEmpty ? .noSpeech : .ready(paragraphs)
        }
    }
}

/// Whether the player can be used for the selected session.
public enum PlayerAvailability: Equatable, Sendable {
    case ready
    /// A recording is being made, and nothing is played into it.
    case blocked
    case deleted
    case unreadable
    /// The session is still being recorded.
    case recording
}

public struct LibraryDetail: Equatable, Sendable {
    public var session: SessionSummary
    public var transcript: TranscriptState
    public var player: PlayerAvailability

    public init(session: SessionSummary, transcript: TranscriptState, player: PlayerAvailability) {
        self.session = session
        self.transcript = transcript
        self.player = player
    }

    /// `transcriptionProgress` is the progress of the transcription now running, from 0 to 1, when the app knows it.
    public init(session: SessionSummary, segments: [Segment], transcriptionProgress: Double?, player: PlayerAvailability) {
        self.init(
            session: session, transcript: TranscriptState(session: session, segments: segments, progress: transcriptionProgress),
            player: player)
    }
}

public struct LibraryState: Sendable {
    public var sections: [LibrarySection]
    /// False when the library has no sessions at all, not even ones hidden by the filter.
    public var hasSessions: Bool
    public var filter: String
    public var selectedID: Int64?
    public var detail: LibraryDetail?
    /// Changes whenever the filter field should take the keyboard focus.
    public var filterFocusRequest: Int
    /// The moment the day headings ("Today", "Yesterday") are judged against.
    public var now: Date
    public var calendar: Calendar

    public init(
        sections: [LibrarySection], hasSessions: Bool, filter: String = "", selectedID: Int64? = nil, detail: LibraryDetail? = nil,
        filterFocusRequest: Int = 0, now: Date = .now, calendar: Calendar = .current
    ) {
        self.sections = sections
        self.hasSessions = hasSessions
        self.filter = filter
        self.selectedID = selectedID
        self.detail = detail
        self.filterFocusRequest = filterFocusRequest
        self.now = now
        self.calendar = calendar
    }
}

public struct LibraryActions {
    public var select: (Int64?) -> Void
    public var setFilter: (String) -> Void
    public var rename: (Int64, String) -> Void
    public var showInFinder: (Int64) -> Void
    public var exportMarkdown: (Int64) -> Void
    public var transcribeAgain: (Int64) -> Void
    public var delete: (Int64) -> Void
    public var togglePlayback: () -> Void
    /// Moves the playhead to a time in seconds, keeping it playing or paused.
    public var seek: (TimeInterval) -> Void
    /// Moves the playhead by a number of seconds.
    public var skip: (TimeInterval) -> Void
    /// Plays from a time in seconds.
    public var playFrom: (TimeInterval) -> Void
    public var setSpeed: (Double) -> Void
    public var setBalance: (PlaybackState.Balance) -> Void

    public init(
        select: @escaping (Int64?) -> Void, setFilter: @escaping (String) -> Void, rename: @escaping (Int64, String) -> Void,
        showInFinder: @escaping (Int64) -> Void, exportMarkdown: @escaping (Int64) -> Void, transcribeAgain: @escaping (Int64) -> Void,
        delete: @escaping (Int64) -> Void, togglePlayback: @escaping () -> Void, seek: @escaping (TimeInterval) -> Void,
        skip: @escaping (TimeInterval) -> Void, playFrom: @escaping (TimeInterval) -> Void, setSpeed: @escaping (Double) -> Void,
        setBalance: @escaping (PlaybackState.Balance) -> Void
    ) {
        self.select = select
        self.setFilter = setFilter
        self.rename = rename
        self.showInFinder = showInFinder
        self.exportMarkdown = exportMarkdown
        self.transcribeAgain = transcribeAgain
        self.delete = delete
        self.togglePlayback = togglePlayback
        self.seek = seek
        self.skip = skip
        self.playFrom = playFrom
        self.setSpeed = setSpeed
        self.setBalance = setBalance
    }
}
