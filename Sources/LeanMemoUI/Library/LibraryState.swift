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

    /// Groups `rows`, which must be newest first, by day. A non-empty `query` keeps the sessions whose title contains every term,
    /// ignoring case and diacritics, and the sessions that have an entry in `matches` or in `screenshotMatches`, the results of the
    /// transcript search and of the screenshot search for it. One pass, and the calendar is asked only when a row falls outside the day
    /// before it.
    public static func make(
        rows: [SessionSummary], query: SearchQuery, matches: [Int64: TranscriptMatch] = [:],
        screenshotMatches: [Int64: ScreenshotMatch] = [:], calendar: Calendar
    ) -> [LibrarySection] {
        var sections: [LibrarySection] = []
        var dayStart = Date.distantFuture
        var dayEnd = Date.distantPast
        for row in rows {
            if !query.isEmpty, matches[row.id] == nil, screenshotMatches[row.id] == nil, !query.matchesTitle(row.title) { continue }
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

/// The paragraphs of the open transcript that match the search, and the one the person has stepped to.
public struct TranscriptSearch: Equatable, Sendable {
    /// The words to emphasise in a matching paragraph.
    public var terms: [String]
    /// The matching paragraphs, in reading order. Never empty.
    public var paragraphIDs: [Int64]
    /// The position of the current match in `paragraphIDs`.
    public var currentIndex: Int
    private var paragraphIDSet: Set<Int64>

    /// Nil when no paragraph matches. `currentIndex` is clamped to the matches.
    public init?(terms: [String], paragraphIDs: [Int64], currentIndex: Int) {
        guard !paragraphIDs.isEmpty else { return nil }
        self.terms = terms
        self.paragraphIDs = paragraphIDs
        self.currentIndex = min(max(currentIndex, 0), paragraphIDs.count - 1)
        paragraphIDSet = Set(paragraphIDs)
    }

    /// The paragraphs that contain every term, in order.
    public static func matchingIDs(in paragraphs: [TranscriptParagraph], terms: [String]) -> [Int64] {
        paragraphs.filter { TextMatches.contains($0.text, allOf: terms) }.map(\.id)
    }

    public var count: Int { paragraphIDs.count }
    public var currentID: Int64 { paragraphIDs[currentIndex] }

    public func contains(_ paragraphID: Int64) -> Bool { paragraphIDSet.contains(paragraphID) }
}

/// A request to show the paragraph of the open transcript that holds a moment, such as the one a citation or a time in the notes points to.
public struct TranscriptReveal: Equatable, Sendable {
    /// The moment, in milliseconds from the start of the meeting.
    public var startMs: Int
    /// Changes with every request, so asking for the same moment again is a new request.
    public var number: Int

    public init(startMs: Int, number: Int) {
        self.startMs = startMs
        self.number = number
    }

    /// The paragraph the moment is in: the one that starts at it, or else the last one that starts before it. A moment before the
    /// first paragraph is in the first. Nil when there are no paragraphs.
    public func paragraph(in paragraphs: [TranscriptParagraph]) -> TranscriptParagraph? {
        paragraphs.first { $0.startMs == startMs } ?? paragraphs.last { $0.startMs <= startMs } ?? paragraphs.first
    }
}

public struct LibraryDetail: Equatable, Sendable {
    public var session: SessionSummary
    public var transcript: TranscriptState
    public var player: PlayerAvailability
    /// Set while a search is active and the transcript has paragraphs that match it.
    public var search: TranscriptSearch?
    public var notes: NotesState
    /// The names of the people invited to the calendar event the recording belongs to, without the person using the Mac.
    public var attendees: [String]
    public var screenshots: ScreenshotsState

    public init(
        session: SessionSummary, transcript: TranscriptState, player: PlayerAvailability, search: TranscriptSearch? = nil,
        notes: NotesState = .none, attendees: [String] = [], screenshots: ScreenshotsState = ScreenshotsState()
    ) {
        self.session = session
        self.transcript = transcript
        self.player = player
        self.search = search
        self.notes = notes
        self.attendees = attendees
        self.screenshots = screenshots
    }

    /// `transcriptionProgress` is the progress of the transcription now running, from 0 to 1, when the app knows it.
    public init(
        session: SessionSummary, segments: [Segment], transcriptionProgress: Double?, player: PlayerAvailability, attendees: [String] = []
    ) {
        self.init(
            session: session, transcript: TranscriptState(session: session, segments: segments, progress: transcriptionProgress),
            player: player, attendees: attendees)
    }
}

public struct LibraryState: Sendable {
    public var sections: [LibrarySection]
    /// False when the library has no sessions at all, not even ones hidden by the filter.
    public var hasSessions: Bool
    /// What is typed in the search field.
    public var filter: String
    /// The search the list and the transcript show the results of. It trails `filter` while the transcript search is running.
    public var query: SearchQuery
    /// The transcript search result for `query`, by session id.
    public var matches: [Int64: TranscriptMatch]
    /// The screenshot search result for `query`, by session id.
    public var screenshotMatches: [Int64: ScreenshotMatch]
    public var selectedID: Int64?
    public var detail: LibraryDetail?
    /// Which view of the selected meeting is shown.
    public var detailTab: DetailTab
    /// True when the detail column shows the Ask view in place of the selected meeting.
    public var isAskShown: Bool
    public var ask: AskState
    /// Changes whenever the filter field should take the keyboard focus.
    public var filterFocusRequest: Int
    /// The moment of the open transcript to show, or nil when nobody asked for one. It ends when the person moves elsewhere.
    public var reveal: TranscriptReveal?
    /// The screenshot of the open Screenshots tab to show, or nil when nobody asked for one. It ends when the person moves elsewhere.
    public var screenshotReveal: ScreenshotReveal?
    /// The moment the day headings ("Today", "Yesterday") are judged against.
    public var now: Date
    public var calendar: Calendar

    public init(
        sections: [LibrarySection], hasSessions: Bool, filter: String = "", query: SearchQuery = SearchQuery(""),
        matches: [Int64: TranscriptMatch] = [:], screenshotMatches: [Int64: ScreenshotMatch] = [:], selectedID: Int64? = nil,
        detail: LibraryDetail? = nil, detailTab: DetailTab = .transcript, isAskShown: Bool = false, ask: AskState = AskState(),
        filterFocusRequest: Int = 0, reveal: TranscriptReveal? = nil, screenshotReveal: ScreenshotReveal? = nil, now: Date = .now,
        calendar: Calendar = .current
    ) {
        self.sections = sections
        self.hasSessions = hasSessions
        self.filter = filter
        self.query = query
        self.matches = matches
        self.screenshotMatches = screenshotMatches
        self.selectedID = selectedID
        self.detail = detail
        self.detailTab = detailTab
        self.isAskShown = isAskShown
        self.ask = ask
        self.filterFocusRequest = filterFocusRequest
        self.reveal = reveal
        self.screenshotReveal = screenshotReveal
        self.now = now
        self.calendar = calendar
    }
}

/// How copied notes or a copied transcript are written to the pasteboard.
public enum CopyStyle {
    /// Headings and lists where the app that pastes supports formatting, plain text elsewhere.
    case formatted
    /// Markdown text.
    case markdown
}

public struct LibraryActions {
    public var select: (Int64?) -> Void
    public var setFilter: (String) -> Void
    public var rename: (Int64, String) -> Void
    public var showInFinder: (Int64) -> Void
    /// Asks where to save the notes and the transcript of a recording, and writes them in a format.
    public var export: (Int64, SessionExport.Format) -> Void
    /// Copies the notes, the transcript or both of a recording to the pasteboard.
    public var copy: (Int64, SessionExport.Content, CopyStyle) -> Void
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
    /// Steps to the next paragraph that matches the search, wrapping around at the end.
    public var nextMatch: () -> Void
    /// Steps to the previous paragraph that matches the search, wrapping around at the start.
    public var previousMatch: () -> Void
    public var setTab: (DetailTab) -> Void
    /// Writes the notes of a meeting, or writes them again.
    public var writeNotes: (Int64) -> Void
    /// Keeps a meeting from the AI (`true`) or allows it again (`false`).
    public var setAIExcluded: (Int64, Bool) -> Void
    public var showAISettings: () -> Void
    public var setAskShown: (Bool) -> Void
    public var ask: (String, AskScope) -> Void
    public var cancelAsk: () -> Void
    /// Opens the meeting a citation points to at its Transcript tab, shows the cited paragraph and plays from it when the audio can play.
    public var openCitation: (AskCitation) -> Void
    /// Switches to the Transcript tab, shows the paragraph that holds a time in milliseconds and plays from it when the audio can play.
    public var revealInTranscript: (Int) -> Void
    /// Opens a screenshot's picture in the default app.
    public var openScreenshot: (Int64) -> Void
    public var showScreenshotInFinder: (Int64) -> Void
    /// Has the AI describe a screenshot, or describe it again.
    public var describeScreenshot: (Int64) -> Void
    public var showRecordingSettings: () -> Void

    public init(
        select: @escaping (Int64?) -> Void, setFilter: @escaping (String) -> Void, rename: @escaping (Int64, String) -> Void,
        showInFinder: @escaping (Int64) -> Void, export: @escaping (Int64, SessionExport.Format) -> Void,
        copy: @escaping (Int64, SessionExport.Content, CopyStyle) -> Void, transcribeAgain: @escaping (Int64) -> Void,
        delete: @escaping (Int64) -> Void, togglePlayback: @escaping () -> Void, seek: @escaping (TimeInterval) -> Void,
        skip: @escaping (TimeInterval) -> Void, playFrom: @escaping (TimeInterval) -> Void, setSpeed: @escaping (Double) -> Void,
        setBalance: @escaping (PlaybackState.Balance) -> Void, nextMatch: @escaping () -> Void, previousMatch: @escaping () -> Void,
        setTab: @escaping (DetailTab) -> Void, writeNotes: @escaping (Int64) -> Void, setAIExcluded: @escaping (Int64, Bool) -> Void,
        showAISettings: @escaping () -> Void, setAskShown: @escaping (Bool) -> Void, ask: @escaping (String, AskScope) -> Void,
        cancelAsk: @escaping () -> Void, openCitation: @escaping (AskCitation) -> Void, revealInTranscript: @escaping (Int) -> Void,
        openScreenshot: @escaping (Int64) -> Void, showScreenshotInFinder: @escaping (Int64) -> Void,
        describeScreenshot: @escaping (Int64) -> Void, showRecordingSettings: @escaping () -> Void
    ) {
        self.select = select
        self.setFilter = setFilter
        self.rename = rename
        self.showInFinder = showInFinder
        self.export = export
        self.copy = copy
        self.transcribeAgain = transcribeAgain
        self.delete = delete
        self.togglePlayback = togglePlayback
        self.seek = seek
        self.skip = skip
        self.playFrom = playFrom
        self.setSpeed = setSpeed
        self.setBalance = setBalance
        self.nextMatch = nextMatch
        self.previousMatch = previousMatch
        self.setTab = setTab
        self.writeNotes = writeNotes
        self.setAIExcluded = setAIExcluded
        self.showAISettings = showAISettings
        self.setAskShown = setAskShown
        self.ask = ask
        self.cancelAsk = cancelAsk
        self.openCitation = openCitation
        self.revealInTranscript = revealInTranscript
        self.openScreenshot = openScreenshot
        self.showScreenshotInFinder = showScreenshotInFinder
        self.describeScreenshot = describeScreenshot
        self.showRecordingSettings = showRecordingSettings
    }
}
