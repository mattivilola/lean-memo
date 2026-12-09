// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoAI
import LeanMemoCore
import LeanMemoUI
import Observation

/// Writes the notes of meetings through the connected AI, one at a time, in the line it shares with the screenshot descriptions.
///
/// A meeting's notes job first describes the screenshots of the meeting that have no description, so the notes see every one.
///
/// Notes are written by themselves for a meeting whose transcript finishes while an AI is connected and automatic notes are on,
/// unless the meeting is kept from the AI. Meetings that were transcribed earlier are never written for by themselves; the person
/// asks for those. What is going on for each meeting is kept in memory only.
@MainActor @Observable
final class NotesService {
    /// The meetings that notes are being written for or failed to be written for.
    private(set) var activity: [Int64: NotesActivity] = [:]

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ai: @MainActor () -> ConnectedAI?
    @ObservationIgnored private let queue: AIQueue
    @ObservationIgnored private let descriptions: DescriptionService
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var store: SessionStore?
    @ObservationIgnored private var observation: Task<Void, Never>?
    /// The transcript status of each meeting when the library was last looked at; nil before the first look.
    @ObservationIgnored private(set) var statuses: [Int64: Session.TranscriptStatus]?

    init(
        settings: AppSettings, ai: @escaping @MainActor () -> ConnectedAI?, queue: AIQueue, descriptions: DescriptionService,
        calendar: Calendar = .current, now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.settings = settings
        self.ai = ai
        self.queue = queue
        self.descriptions = descriptions
        self.calendar = calendar
        self.now = now
    }

    /// Follows a library; nil stops. Work for the previous library is dropped.
    func setStore(_ store: SessionStore?) {
        observation?.cancel()
        observation = nil
        queue.cancelAll()
        activity = [:]
        statuses = nil
        self.store = store
        guard let store else { return }
        observation = Task { [weak self] in
            do {
                for try await rows in store.observeSessions() { self?.apply(rows: rows) }
            } catch {
                AppLog.app.error("observing the library for notes failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Writes the notes of a meeting, or writes them again. Does nothing while no AI is connected or for a meeting kept from it.
    func write(sessionID: Int64) {
        guard ai() != nil, let session = try? store?.session(id: sessionID), !session.aiExcluded else { return }
        enqueue(sessionID)
    }

    /// Drops the write that waits or runs for a meeting, and the descriptions of its screenshots that wait, for example because it was
    /// kept from the AI.
    func cancel(sessionID: Int64) {
        descriptions.cancel(sessionID: sessionID)
        activity[sessionID] = nil
    }

    /// Drops every write and every description, the ones that run and the ones that wait, for example because the AI was
    /// disconnected. Nothing they were writing is saved.
    func cancelAll() {
        descriptions.cancelAll()
        activity = [:]
    }

    // MARK: Automatic notes

    /// Looks for transcripts that finished since the last look. The first look only learns the library, so older meetings are left alone.
    private func apply(rows: [SessionSummary]) {
        let previous = statuses
        statuses = Dictionary(rows.map { ($0.id, $0.transcriptStatus) }, uniquingKeysWith: { $1 })
        guard let previous, settings.aiNotesAutomatic else { return }
        for row in rows where row.transcriptStatus == .done && !row.aiExcluded {
            guard let before = previous[row.id], before != .done, ai() != nil else { continue }
            // A transcript made again leaves the notes it has; the person writes them again if they want to.
            guard (try? store?.notes(for: row.id)) == nil else { continue }
            enqueue(row.id)
        }
    }

    // MARK: Queue

    private func enqueue(_ sessionID: Int64) {
        let job = AIQueue.Job.notes(sessionID: sessionID)
        guard !queue.contains(job) else { return }
        activity[sessionID] = .writing
        queue.enqueue(job) { [weak self] in await self?.perform(sessionID) }
    }

    private func perform(_ id: Int64) async {
        guard let store, let ai = ai() else {
            activity[id] = nil
            return
        }
        do {
            guard let session = try store.session(id: id), !session.aiExcluded else {
                activity[id] = nil
                return
            }
            let paragraphs = TranscriptParagraph.merging(try store.segments(for: id))
            guard !paragraphs.isEmpty else {
                activity[id] = nil
                return
            }
            await descriptions.describeMissing(sessionID: id)
            guard !Task.isCancelled else { return }
            let input = NotesInput(
                session: session, attendees: try store.attendees(for: id), paragraphs: paragraphs, screenshots: try store.screenshots(for: id))
            let content = try await NotesWriter(provider: ai.provider, calendar: calendar).write(input)
            // The meeting may have been kept from the AI, or the write cancelled, while the AI was answering.
            guard !Task.isCancelled, try store.session(id: id)?.aiExcluded == false else { return }
            try store.saveNotes(
                SessionNotes(
                    sessionID: id, content: content, model: ai.source.model, endpointHost: ai.source.host, isLocal: ai.source.isLocal,
                    createdAt: now()))
            if let title = content.title { try store.saveAITitle(title, for: id) }
            activity[id] = nil
        } catch is CancellationError {
            return
        } catch let error as AIError {
            guard !Task.isCancelled else { return }
            activity[id] = .failed(error)
        } catch {
            AppLog.app.error("writing notes failed: \(String(describing: error), privacy: .public)")
            guard !Task.isCancelled else { return }
            activity[id] = nil
        }
    }
}
