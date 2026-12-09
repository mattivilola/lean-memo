// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoAI
import LeanMemoCore
import LeanMemoUI
import Observation

/// Has the connected AI describe the screenshots of recordings, one at a time in the line it shares with the notes.
///
/// A screenshot of a recording is described by itself once it is stored and its text has been read, while an AI is connected and
/// automatic notes are on, unless the meeting is kept from the AI. Screenshots from before are described when the person asks, or
/// when notes are written for their meeting. What is going on for each screenshot is kept in memory only.
@MainActor @Observable
final class DescriptionService {
    /// The screenshots that are being described or failed to be, by screenshot id.
    private(set) var activity: [Int64: DescriptionActivity] = [:]

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ai: @MainActor () -> ConnectedAI?
    @ObservationIgnored private let queue: AIQueue
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var store: SessionStore?
    /// The session of each screenshot in `activity`, so a session's screenshots can be told apart.
    @ObservationIgnored private var sessions: [Int64: Int64] = [:]

    init(settings: AppSettings, ai: @escaping @MainActor () -> ConnectedAI?, queue: AIQueue, now: @escaping @MainActor () -> Date = { .now }) {
        self.settings = settings
        self.ai = ai
        self.queue = queue
        self.now = now
    }

    /// Follows a library; nil stops. Work for the previous library is dropped.
    func setStore(_ store: SessionStore?) {
        cancelAll()
        self.store = store
    }

    /// A screenshot was taken and its text read. It is described when that is wanted: an AI is connected, automatic notes are on, it
    /// belongs to a recording and the meeting is not kept from the AI.
    func screenshotRecognised(id: Int64) {
        guard settings.aiNotesAutomatic else { return }
        enqueue(id, replacing: false)
    }

    /// Describes a screenshot, or describes it again. Does nothing while no AI is connected or for a meeting kept from it.
    func describe(screenshotID id: Int64) {
        enqueue(id, replacing: true)
    }

    /// Drops the descriptions of a session's screenshots that wait or run, and the notes job of the session when it runs.
    func cancel(sessionID: Int64) {
        queue.cancel(sessionID: sessionID)
        for (id, session) in sessions where session == sessionID {
            activity[id] = nil
            sessions[id] = nil
        }
    }

    /// Drops all the AI's work, what waits and what runs, for example because the AI was disconnected. Nothing is saved from it.
    func cancelAll() {
        queue.cancelAll()
        activity = [:]
        sessions = [:]
    }

    /// Describes the session's screenshots that have no description yet, in the order they were taken, for the notes job that is
    /// running. A screenshot that cannot be described is left without one, and the others are still described.
    func describeMissing(sessionID: Int64) async {
        guard let store, ai() != nil, let screenshots = try? store.screenshots(for: sessionID) else { return }
        let missing = screenshots.compactMap { $0.description == nil ? $0.id : nil }
        for id in missing {
            activity[id] = .describing
            sessions[id] = sessionID
        }
        for id in missing {
            guard !Task.isCancelled else { return }
            await describeNow(id, replacing: false)
        }
    }

    // MARK: Queue

    private func enqueue(_ id: Int64, replacing: Bool) {
        guard ai() != nil, let store, let screenshot = try? store.screenshot(id: id), let sessionID = screenshot.sessionID,
              let session = try? store.session(id: sessionID), !session.aiExcluded
        else { return }
        let job = AIQueue.Job.screenshot(id: id, sessionID: sessionID)
        guard !queue.contains(job) else { return }
        activity[id] = .describing
        sessions[id] = sessionID
        queue.enqueue(job) { [weak self] in await self?.describeNow(id, replacing: replacing) }
    }

    private func finish(_ id: Int64) {
        activity[id] = nil
        sessions[id] = nil
    }

    private func describeNow(_ id: Int64, replacing: Bool) async {
        guard let store, let ai = ai(), let screenshot = try? store.screenshot(id: id), let sessionID = screenshot.sessionID,
              let session = try? store.session(id: sessionID), !session.aiExcluded, replacing || screenshot.description == nil
        else { return finish(id) }
        activity[id] = .describing
        sessions[id] = sessionID
        do {
            let jpeg = try await ImageForAI.jpegData(forFileAt: store.storage.url(forRelativePath: screenshot.relativePath))
            let description = try await ScreenshotDescriber(provider: ai.provider).describe(
                jpeg: jpeg, meetingTitle: session.title, offsetMs: screenshot.offsetMs, recognizedText: screenshot.text)
            // The meeting may have been kept from the AI, or the work cancelled, while the AI was answering.
            guard !Task.isCancelled, try store.session(id: sessionID)?.aiExcluded == false else { return }
            try store.saveDescription(description, source: ai.source, at: now(), for: id)
            finish(id)
        } catch is CancellationError {
            return
        } catch let error as AIError {
            guard !Task.isCancelled else { return }
            activity[id] = .failed(error)
        } catch {
            AppLog.app.error("describing a screenshot failed: \(String(describing: error), privacy: .public)")
            guard !Task.isCancelled else { return }
            finish(id)
        }
    }
}
