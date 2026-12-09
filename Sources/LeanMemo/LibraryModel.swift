// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoAI
import LeanMemoCore
import LeanMemoUI
import Observation

/// What the Library window asks the app to do.
@MainActor
protocol LibraryCommands: AnyObject {
    func rename(sessionID: Int64, to title: String)
    func delete(sessionID: Int64)
    func showInFinder(sessionID: Int64)
    /// Shows the picture of a screenshot in Finder.
    func showInFinder(screenshotID: Int64)
    /// Opens the picture of a screenshot in the default app.
    func open(screenshotID: Int64)
    /// Has the AI describe a screenshot, or describe it again.
    func describe(screenshotID: Int64)
    /// Asks where to save the notes and the transcript, and writes them in a format.
    func export(sessionID: Int64, as format: SessionExport.Format)
    /// Copies the notes, the transcript or both to the pasteboard.
    func copy(sessionID: Int64, content: SessionExport.Content, style: CopyStyle)
    func transcribeAgain(sessionID: Int64)
    /// Writes the notes of a meeting, or writes them again.
    func writeNotes(sessionID: Int64)
    /// Keeps a meeting from the AI, or allows it again.
    func setAIExcluded(_ isExcluded: Bool, for sessionID: Int64)
    func showSettings(_ pane: SettingsPane?)
    func showAbout()
    /// False in a build without an updater.
    var canCheckForUpdates: Bool { get }
    func checkForUpdates()
    func quit()
}

extension AppCommands: LibraryCommands {}

/// What the Library window shows and does: the list of sessions, the selected session with its transcript, and the player.
/// It reads the database only while the window is open.
@MainActor @Observable
final class LibraryModel {
    private static let speedKey = "libraryPlaybackSpeed"

    /// What is typed in the search field.
    private(set) var filter = ""
    /// The search whose results the list and the transcript show. It follows `filter` once the transcript search has answered.
    private(set) var query = SearchQuery("")
    private(set) var matches: [Int64: TranscriptMatch] = [:]
    private(set) var screenshotMatches: [Int64: ScreenshotMatch] = [:]
    private(set) var selectedID: Int64?
    private(set) var filterFocusRequest = 0
    private(set) var hasSessions = false
    private(set) var sections: [LibrarySection] = []
    private(set) var detail: LibraryDetail?
    /// The progress of the transcription now running, from 0 to 1, for whoever runs the transcription queue to set.
    var transcriptionProgress: Double? {
        didSet { if transcriptionProgress != oldValue { refreshDetail() } }
    }

    /// Which view of the selected meeting is shown.
    private(set) var detailTab = DetailTab.transcript
    private(set) var isAskShown = false
    /// The moment of the open transcript the person was sent to by a citation or a time in the notes, until they move elsewhere.
    private(set) var reveal: TranscriptReveal?
    /// The screenshot of the open Screenshots tab the person was sent to by a citation, until they move elsewhere.
    private(set) var screenshotReveal: ScreenshotReveal?
    /// Whether an AI is connected, for whoever owns the connection to set. A question that is being answered is cancelled when it ends.
    var isAIConnected = false {
        didSet {
            guard isAIConnected != oldValue else { return }
            if !isAIConnected { ask.cancel() }
            refreshDetail()
        }
    }
    /// What is going on with the notes of each meeting, for whoever writes them to set.
    var notesActivity: [Int64: NotesActivity] = [:] {
        didSet { if notesActivity != oldValue { refreshDetail() } }
    }
    /// What is going on with the description of each screenshot, for whoever describes them to set.
    var descriptionActivity: [Int64: DescriptionActivity] = [:] {
        didSet { if descriptionActivity != oldValue { refreshDetail() } }
    }

    @ObservationIgnored let playback = PlaybackState()
    @ObservationIgnored let player: AudioPlayer
    @ObservationIgnored private let commands: any LibraryCommands
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let ask: AskModel
    @ObservationIgnored private var store: SessionStore?
    @ObservationIgnored private var notes: SessionNotes?
    @ObservationIgnored private var notesTask: Task<Void, Never>?
    /// A time to play from once the audio of the meeting a citation opened is loaded.
    @ObservationIgnored private var pendingPlay: (sessionID: Int64, seconds: TimeInterval)?
    @ObservationIgnored private var revealCount = 0
    @ObservationIgnored private var screenshotRevealCount = 0
    @ObservationIgnored private var rows: [SessionSummary] = []
    @ObservationIgnored private var segments: [Segment] = []
    @ObservationIgnored private var screenshots: [Screenshot] = []
    @ObservationIgnored private var attendees: [String] = []
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var isCapturing = false
    @ObservationIgnored private var audioFailed = false
    @ObservationIgnored private var loadedAudioID: Int64?
    @ObservationIgnored private var sessionsTask: Task<Void, Never>?
    @ObservationIgnored private var segmentsTask: Task<Void, Never>?
    @ObservationIgnored private var attendeesTask: Task<Void, Never>?
    @ObservationIgnored private var screenshotsTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Which of the selected transcript's matching paragraphs the person has stepped to.
    @ObservationIgnored private var matchIndex = 0
    /// The paragraphs that matched, kept while neither they nor the terms change.
    @ObservationIgnored private var paragraphMatches: (paragraphs: [TranscriptParagraph], terms: [String], ids: [Int64])?
    /// The screenshots that matched, kept while neither they nor the terms change.
    @ObservationIgnored private var screenshotMatchIDs: (screenshots: [Screenshot], terms: [String], ids: Set<Int64>)?

    init(
        store: SessionStore?, commands: any LibraryCommands, defaults: UserDefaults = .standard,
        ai: @escaping @MainActor () -> ConnectedAI? = { nil }
    ) {
        self.store = store
        self.commands = commands
        self.defaults = defaults
        ask = AskModel(ai: ai)
        ask.setStore(store)
        player = AudioPlayer(state: playback)
        let speed = defaults.double(forKey: Self.speedKey)
        player.setSpeed(PlaybackState.speeds.contains(speed) ? speed : 1)
    }

    var state: LibraryState {
        LibraryState(
            sections: sections, hasSessions: hasSessions, filter: filter, query: query, matches: matches,
            screenshotMatches: screenshotMatches, selectedID: selectedID, detail: detail, detailTab: detailTab, isAskShown: isAskShown,
            ask: askState, filterFocusRequest: filterFocusRequest, reveal: reveal, screenshotReveal: screenshotReveal)
    }

    private var askState: AskState {
        // Only a meeting whose transcript is ready and that is not kept from the AI can be asked about alone.
        var meeting = selectedSession.flatMap { $0.transcriptStatus == .done && !$0.aiExcluded ? $0 : nil }
        if !isAIConnected { meeting = nil }
        return AskState(
            isConnected: isAIConnected, phase: ask.phase, question: ask.question, scope: ask.scope, meeting: meeting,
            focusRequest: ask.focusRequest)
    }

    var selectedSession: SessionSummary? { rows.first { $0.id == selectedID } }

    // MARK: Lifecycle

    /// Follows the library; an open window moves to the new store.
    func setStore(_ store: SessionStore?) {
        let wasOpen = isOpen
        close()
        self.store = store
        ask.setStore(store)
        rows = []
        sections = []
        hasSessions = false
        selectedID = nil
        detail = nil
        if wasOpen { open(selecting: nil) }
    }

    /// Starts following the database. `id` is the session to select, or nil to keep the selection.
    func open(selecting id: Int64?) {
        if id != nil, filter != "" { setFilter("") }
        isOpen = true
        if let store, sessionsTask == nil {
            apply(rows: (try? store.sessionSummaries()) ?? [])
            sessionsTask = Task { [weak self] in
                do {
                    for try await rows in store.observeSessions() { self?.apply(rows: rows) }
                } catch {
                    AppLog.app.error("observing the library failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
        if let id { select(id) }
    }

    /// Stops reading the database and playing.
    func close() {
        isOpen = false
        sessionsTask?.cancel()
        sessionsTask = nil
        segmentsTask?.cancel()
        segmentsTask = nil
        notesTask?.cancel()
        notesTask = nil
        notes = nil
        pendingPlay = nil
        attendeesTask?.cancel()
        attendeesTask = nil
        screenshotsTask?.cancel()
        screenshotsTask = nil
        searchTask?.cancel()
        searchTask = nil
        segments = []
        screenshots = []
        attendees = []
        loadedAudioID = nil
        selectedID = nil
        detail = nil
        detailTab = .transcript
        isAskShown = false
        reveal = nil
        screenshotReveal = nil
        ask.reset()
        filter = ""
        query = SearchQuery("")
        matches = [:]
        screenshotMatches = [:]
        matchIndex = 0
        paragraphMatches = nil
        screenshotMatchIDs = nil
        rebuildSections()
        player.unload()
        playback.setParagraphs([])
    }

    func setVisible(_ isVisible: Bool) {
        player.isVisible = isVisible
    }

    /// A recording in progress stops playback and keeps it off.
    func setCapturing(_ isCapturing: Bool) {
        guard self.isCapturing != isCapturing else { return }
        self.isCapturing = isCapturing
        if isCapturing { player.pause() }
        refreshDetail()
    }

    // MARK: Data

    private func apply(rows: [SessionSummary]) {
        guard rows != self.rows else { return }
        self.rows = rows
        hasSessions = !rows.isEmpty
        rebuildSections()
        // A transcript saved or a session deleted changes what the search finds.
        search()
        if selectedID == nil || !rows.contains(where: { $0.id == selectedID }) {
            select(sections.first?.rows.first?.id)
        } else {
            refreshDetail()
            loadAudioIfNeeded()
        }
    }

    private func rebuildSections() {
        sections = LibrarySection.make(rows: rows, query: query, matches: matches, screenshotMatches: screenshotMatches, calendar: .current)
    }

    func setFilter(_ filter: String) {
        guard self.filter != filter else { return }
        self.filter = filter
        search()
    }

    /// Shows what the filter finds. A filter that only titles can answer is shown at once; otherwise the list changes once, when the
    /// search of the transcripts and the screenshots has answered. A newer search replaces an older one that is still running.
    private func search() {
        searchTask?.cancel()
        searchTask = nil
        let query = SearchQuery(filter)
        guard let store, !query.indexedTerms.isEmpty else {
            show(query: query, matches: [:], screenshotMatches: [:])
            return
        }
        searchTask = Task { [weak self] in
            do {
                async let transcripts = store.searchTranscripts(query)
                async let screenshots = store.searchScreenshots(query)
                let (matches, screenshotMatches) = try await (transcripts, screenshots)
                guard !Task.isCancelled else { return }
                self?.show(query: query, matches: matches, screenshotMatches: screenshotMatches)
            } catch is CancellationError {
                return
            } catch {
                AppLog.app.error("searching the library failed: \(String(describing: error), privacy: .public)")
                self?.show(query: query, matches: [:], screenshotMatches: [:])
            }
        }
    }

    private func show(query: SearchQuery, matches: [Int64: TranscriptMatch], screenshotMatches: [Int64: ScreenshotMatch]) {
        guard query != self.query || matches != self.matches || screenshotMatches != self.screenshotMatches else { return }
        if query.indexedTerms != self.query.indexedTerms { matchIndex = 0 }
        self.query = query
        self.matches = matches
        self.screenshotMatches = screenshotMatches
        rebuildSections()
        refreshDetail()
    }

    func focusFilter() {
        filterFocusRequest += 1
    }

    func select(_ id: Int64?) {
        guard id != selectedID || segmentsTask == nil else { return }
        if id != selectedID { matchIndex = 0 }
        reveal = nil
        screenshotReveal = nil
        selectedID = id
        segmentsTask?.cancel()
        segmentsTask = nil
        notesTask?.cancel()
        notesTask = nil
        notes = nil
        if id != pendingPlay?.sessionID { pendingPlay = nil }
        attendeesTask?.cancel()
        attendeesTask = nil
        screenshotsTask?.cancel()
        screenshotsTask = nil
        segments = []
        screenshots = []
        attendees = []
        playback.setParagraphs([])
        audioFailed = false
        loadedAudioID = nil
        player.unload()
        guard let id, let store else {
            refreshDetail()
            return
        }
        segments = (try? store.segments(for: id)) ?? []
        screenshots = (try? store.screenshots(for: id)) ?? []
        notes = try? store.notes(for: id)
        notesTask = Task { [weak self] in
            do {
                for try await notes in store.observeNotes(for: id) {
                    guard let self, self.selectedID == id, notes != self.notes else { continue }
                    self.notes = notes
                    self.refreshDetail()
                }
            } catch {
                AppLog.app.error("observing notes failed: \(String(describing: error), privacy: .public)")
            }
        }
        attendees = ((try? store.attendees(for: id)) ?? []).map(\.name)
        refreshDetail()
        loadAudioIfNeeded()
        attendeesTask = Task { [weak self] in
            do {
                for try await attendees in store.observeAttendees(for: id) {
                    let names = attendees.map(\.name)
                    guard let self, self.selectedID == id, names != self.attendees else { continue }
                    self.attendees = names
                    self.refreshDetail()
                }
            } catch {
                AppLog.app.error("observing the attendees failed: \(String(describing: error), privacy: .public)")
            }
        }
        screenshotsTask = Task { [weak self] in
            do {
                for try await screenshots in store.observeScreenshots(for: id) {
                    guard let self, self.selectedID == id, screenshots != self.screenshots else { continue }
                    self.screenshots = screenshots
                    self.refreshDetail()
                }
            } catch {
                AppLog.app.error("observing the screenshots failed: \(String(describing: error), privacy: .public)")
            }
        }
        segmentsTask = Task { [weak self] in
            do {
                for try await segments in store.observeSegments(for: id) {
                    guard let self, self.selectedID == id, segments != self.segments else { continue }
                    self.segments = segments
                    self.refreshDetail()
                }
            } catch {
                AppLog.app.error("observing a transcript failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func refreshDetail() {
        guard let session = selectedSession else {
            detail = nil
            return
        }
        let availability: PlayerAvailability
        if session.status == .recording {
            availability = .recording
        } else if !session.hasAudio {
            availability = .deleted
        } else if audioFailed {
            availability = .unreadable
        } else if isCapturing {
            availability = .blocked
        } else {
            availability = .ready
        }
        let progress = session.transcriptStatus == .running ? transcriptionProgress : nil
        var detail = LibraryDetail(
            session: session, segments: segments, transcriptionProgress: progress, player: availability, attendees: attendees)
        detail.notes = NotesState.make(
            session: session, hasTranscript: session.transcriptStatus == .done, notes: notes, activity: notesActivity[session.id],
            isConnected: isAIConnected)
        detail.screenshots = screenshotsState(for: session)
        if case .ready(let paragraphs) = detail.transcript {
            detail.search = TranscriptSearch(
                terms: query.indexedTerms, paragraphIDs: matchingParagraphIDs(in: paragraphs, terms: query.indexedTerms), currentIndex: matchIndex)
            matchIndex = detail.search?.currentIndex ?? 0
        }
        guard detail != self.detail else { return }
        self.detail = detail
        if case .ready(let paragraphs) = detail.transcript {
            playback.setParagraphs(paragraphs)
        } else {
            playback.setParagraphs([])
        }
    }

    private func screenshotsState(for session: SessionSummary) -> ScreenshotsState {
        let ids = matchingScreenshotIDs()
        let cards = screenshots.compactMap { screenshot -> ScreenshotCard? in
            guard let id = screenshot.id, let store else { return nil }
            return ScreenshotCard(
                screenshot: screenshot, url: store.storage.url(forRelativePath: screenshot.relativePath), activity: descriptionActivity[id],
                isMatch: ids.contains(id))
        }
        return ScreenshotsState(cards: cards, canDescribe: isAIConnected && !session.aiExcluded)
    }

    private func matchingScreenshotIDs() -> Set<Int64> {
        let terms = query.indexedTerms
        guard !terms.isEmpty else { return [] }
        if let cached = screenshotMatchIDs, cached.terms == terms, cached.screenshots == screenshots { return cached.ids }
        let ids = ScreenshotsState.matchingIDs(in: screenshots, terms: terms)
        screenshotMatchIDs = (screenshots, terms, ids)
        return ids
    }

    private func matchingParagraphIDs(in paragraphs: [TranscriptParagraph], terms: [String]) -> [Int64] {
        guard !terms.isEmpty else { return [] }
        if let cached = paragraphMatches, cached.terms == terms, cached.paragraphs == paragraphs { return cached.ids }
        let ids = TranscriptSearch.matchingIDs(in: paragraphs, terms: terms)
        paragraphMatches = (paragraphs, terms, ids)
        return ids
    }

    /// Whether there is a match to step to in the selected transcript.
    var canStepMatch: Bool { detail?.search != nil }

    /// Moves to the next (`1`) or previous (`-1`) matching paragraph of the selected transcript, wrapping around at the ends.
    func stepMatch(by step: Int) {
        guard let count = detail?.search?.count else { return }
        matchIndex = ((matchIndex + step) % count + count) % count
        refreshDetail()
    }

    // MARK: Audio

    /// Loads the audio of the selected session when it has some that can be played and is not loaded yet.
    private func loadAudioIfNeeded() {
        guard let session = selectedSession, let store, session.status != .recording else { return }
        if !session.hasAudio {
            if loadedAudioID == session.id { player.unload() }
            loadedAudioID = nil
            return
        }
        guard loadedAudioID != session.id, !audioFailed, let record = try? store.session(id: session.id), let file = record.audioFile else { return }
        loadedAudioID = session.id
        let url = store.storage.url(forRelativePath: record.folderPath).appending(path: file)
        Task { [weak self, player] in
            do {
                try await player.load(url: url, sessionID: session.id)
                self?.applyPendingPlay(for: session.id)
            } catch {
                guard let self, self.selectedID == session.id else { return }
                self.audioFailed = true
                self.refreshDetail()
            }
        }
    }

    /// Plays from the time a citation pointed to, now that the audio of its meeting is loaded.
    private func applyPendingPlay(for sessionID: Int64) {
        guard let pending = pendingPlay, pending.sessionID == sessionID, selectedID == sessionID else { return }
        pendingPlay = nil
        play(from: pending.seconds)
    }

    private var canPlay: Bool {
        guard let detail, detail.player == .ready else { return false }
        return playback.sessionID == detail.session.id
    }

    func togglePlayback() {
        if canPlay { player.toggle() }
    }

    func skip(by seconds: TimeInterval) {
        if canPlay { player.skip(by: seconds) }
    }

    func seek(to seconds: TimeInterval) {
        if canPlay { player.seek(to: seconds) }
    }

    func play(from seconds: TimeInterval) {
        if canPlay { player.play(from: seconds) }
    }

    func setSpeed(_ speed: Double) {
        player.setSpeed(speed)
        defaults.set(speed, forKey: Self.speedKey)
    }

    // MARK: Notes and Ask

    func setDetailTab(_ tab: DetailTab) {
        guard tab != detailTab else { return }
        detailTab = tab
        reveal = nil
        screenshotReveal = nil
    }

    func setAskShown(_ isShown: Bool) {
        guard isShown != isAskShown else { return }
        isAskShown = isShown
        reveal = nil
        screenshotReveal = nil
        if isShown { ask.requestFocus() }
    }

    func askQuestion(_ question: String, in scope: AskScope) {
        ask.ask(question, in: scope)
    }

    /// Opens the meeting a citation points to and shows what it cites: the paragraph at its Transcript tab, where the audio plays from
    /// there when it can, now or once it is loaded; or the screenshot at its Screenshots tab.
    func openCitation(_ citation: AskCitation) {
        if filter != "" { setFilter("") }
        isAskShown = false
        if let screenshotID = citation.screenshotID {
            detailTab = .screenshots
            select(citation.sessionID)
            screenshotRevealCount += 1
            screenshotReveal = ScreenshotReveal(screenshotID: screenshotID, number: screenshotRevealCount)
            return
        }
        detailTab = .transcript
        let seconds = TimeInterval(citation.startMs) / 1000
        if selectedID == citation.sessionID, canPlay {
            play(from: seconds)
        } else {
            pendingPlay = (citation.sessionID, seconds)
            select(citation.sessionID)
        }
        requestReveal(atMs: citation.startMs)
    }

    /// Switches to the Transcript tab and shows the paragraph that holds a time from the notes. The audio plays from there when it can.
    func revealInTranscript(_ startMs: Int) {
        detailTab = .transcript
        requestReveal(atMs: startMs)
        play(from: TimeInterval(startMs) / 1000)
    }

    /// Asks the transcript to show a moment. It is a new request even when the moment is the one that was asked for last.
    private func requestReveal(atMs startMs: Int) {
        revealCount += 1
        reveal = TranscriptReveal(startMs: startMs, number: revealCount)
    }

    // MARK: Actions

    func delete(_ id: Int64) {
        if id == selectedID {
            let visible = sections.flatMap(\.rows)
            let index = visible.firstIndex { $0.id == id }
            let neighbour = index.flatMap { visible.indices.contains($0 + 1) ? visible[$0 + 1] : ($0 > 0 ? visible[$0 - 1] : nil) }
            select(neighbour?.id)
        }
        commands.delete(sessionID: id)
    }

    var actions: LibraryActions {
        LibraryActions(
            select: { [self] in select($0) }, setFilter: { [self] in setFilter($0) },
            rename: { [commands] in commands.rename(sessionID: $0, to: $1) },
            showInFinder: { [commands] in commands.showInFinder(sessionID: $0) },
            export: { [commands] in commands.export(sessionID: $0, as: $1) },
            copy: { [commands] in commands.copy(sessionID: $0, content: $1, style: $2) },
            transcribeAgain: { [commands] in commands.transcribeAgain(sessionID: $0) },
            delete: { [self] in delete($0) }, togglePlayback: { [self] in togglePlayback() },
            seek: { [self] in seek(to: $0) }, skip: { [self] in skip(by: $0) }, playFrom: { [self] in play(from: $0) },
            setSpeed: { [self] in setSpeed($0) }, setBalance: { [player] in player.setBalance($0) },
            nextMatch: { [self] in stepMatch(by: 1) }, previousMatch: { [self] in stepMatch(by: -1) },
            setTab: { [self] in setDetailTab($0) }, writeNotes: { [commands] in commands.writeNotes(sessionID: $0) },
            setAIExcluded: { [commands] in commands.setAIExcluded($1, for: $0) },
            showAISettings: { [commands] in commands.showSettings(.ai) }, setAskShown: { [self] in setAskShown($0) },
            ask: { [self] in askQuestion($0, in: $1) }, cancelAsk: { [ask] in ask.cancel() },
            openCitation: { [self] in openCitation($0) }, revealInTranscript: { [self] in revealInTranscript($0) },
            openScreenshot: { [commands] in commands.open(screenshotID: $0) },
            showScreenshotInFinder: { [commands] in commands.showInFinder(screenshotID: $0) },
            describeScreenshot: { [commands] in commands.describe(screenshotID: $0) },
            showRecordingSettings: { [commands] in commands.showSettings(.recording) })
    }
}
