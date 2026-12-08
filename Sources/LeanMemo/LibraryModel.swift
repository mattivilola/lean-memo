// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoUI
import Observation

/// What the Library window asks the app to do.
@MainActor
protocol LibraryCommands: AnyObject {
    func rename(sessionID: Int64, to title: String)
    func delete(sessionID: Int64)
    func showInFinder(sessionID: Int64)
    func exportMarkdown(sessionID: Int64)
    func transcribeAgain(sessionID: Int64)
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

    private(set) var filter = ""
    private(set) var selectedID: Int64?
    private(set) var filterFocusRequest = 0
    private(set) var hasSessions = false
    private(set) var sections: [LibrarySection] = []
    private(set) var detail: LibraryDetail?
    /// The progress of the transcription now running, from 0 to 1, for whoever runs the transcription queue to set.
    var transcriptionProgress: Double? {
        didSet { if transcriptionProgress != oldValue { refreshDetail() } }
    }

    @ObservationIgnored let playback = PlaybackState()
    @ObservationIgnored let player: AudioPlayer
    @ObservationIgnored private let commands: any LibraryCommands
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var store: SessionStore?
    @ObservationIgnored private var rows: [SessionSummary] = []
    @ObservationIgnored private var segments: [Segment] = []
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var isCapturing = false
    @ObservationIgnored private var audioFailed = false
    @ObservationIgnored private var loadedAudioID: Int64?
    @ObservationIgnored private var sessionsTask: Task<Void, Never>?
    @ObservationIgnored private var segmentsTask: Task<Void, Never>?

    init(store: SessionStore?, commands: any LibraryCommands, defaults: UserDefaults = .standard) {
        self.store = store
        self.commands = commands
        self.defaults = defaults
        player = AudioPlayer(state: playback)
        let speed = defaults.double(forKey: Self.speedKey)
        player.setSpeed(PlaybackState.speeds.contains(speed) ? speed : 1)
    }

    var state: LibraryState {
        LibraryState(
            sections: sections, hasSessions: hasSessions, filter: filter, selectedID: selectedID, detail: detail,
            filterFocusRequest: filterFocusRequest)
    }

    var selectedSession: SessionSummary? { rows.first { $0.id == selectedID } }

    // MARK: Lifecycle

    /// Follows the library; an open window moves to the new store.
    func setStore(_ store: SessionStore?) {
        let wasOpen = isOpen
        close()
        self.store = store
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
        segments = []
        loadedAudioID = nil
        selectedID = nil
        detail = nil
        filter = ""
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
        if selectedID == nil || !rows.contains(where: { $0.id == selectedID }) {
            select(sections.first?.rows.first?.id)
        } else {
            refreshDetail()
            loadAudioIfNeeded()
        }
    }

    private func rebuildSections() {
        sections = LibrarySection.make(rows: rows, filter: filter, calendar: .current)
    }

    func setFilter(_ filter: String) {
        guard self.filter != filter else { return }
        self.filter = filter
        rebuildSections()
    }

    func focusFilter() {
        filterFocusRequest += 1
    }

    func select(_ id: Int64?) {
        guard id != selectedID || segmentsTask == nil else { return }
        selectedID = id
        segmentsTask?.cancel()
        segmentsTask = nil
        segments = []
        playback.setParagraphs([])
        audioFailed = false
        loadedAudioID = nil
        player.unload()
        guard let id, let store else {
            refreshDetail()
            return
        }
        segments = (try? store.segments(for: id)) ?? []
        refreshDetail()
        loadAudioIfNeeded()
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
        let detail = LibraryDetail(session: session, segments: segments, transcriptionProgress: progress, player: availability)
        guard detail != self.detail else { return }
        self.detail = detail
        if case .ready(let paragraphs) = detail.transcript {
            playback.setParagraphs(paragraphs)
        } else {
            playback.setParagraphs([])
        }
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
            } catch {
                guard let self, self.selectedID == session.id else { return }
                self.audioFailed = true
                self.refreshDetail()
            }
        }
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
            exportMarkdown: { [commands] in commands.exportMarkdown(sessionID: $0) },
            transcribeAgain: { [commands] in commands.transcribeAgain(sessionID: $0) },
            delete: { [self] in delete($0) }, togglePlayback: { [self] in togglePlayback() },
            seek: { [self] in seek(to: $0) }, skip: { [self] in skip(by: $0) }, playFrom: { [self] in play(from: $0) },
            setSpeed: { [self] in setSpeed($0) }, setBalance: { [player] in player.setBalance($0) })
    }
}
