// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The one line all of the AI's work stands in: notes and screenshot descriptions run one at a time, in the order they were asked for,
/// so the server never gets two requests from Lean Memo at once.
@MainActor
final class AIQueue {
    /// What a piece of work is for.
    enum Job: Hashable {
        case notes(sessionID: Int64)
        case screenshot(id: Int64, sessionID: Int64)

        var sessionID: Int64 {
            switch self {
            case .notes(let sessionID), .screenshot(_, let sessionID): sessionID
            }
        }
    }

    private var waiting: [(job: Job, work: @MainActor () async -> Void)] = []
    private var running: (job: Job, task: Task<Void, Never>)?

    /// Whether the job waits or runs.
    func contains(_ job: Job) -> Bool {
        running?.job == job || waiting.contains { $0.job == job }
    }

    /// Puts the job last in the line. Does nothing when it already waits or runs.
    func enqueue(_ job: Job, work: @escaping @MainActor () async -> Void) {
        guard !contains(job) else { return }
        waiting.append((job, work))
        pump()
    }

    /// Drops the jobs of a session that wait, and cancels the one that runs when it is the session's.
    func cancel(sessionID: Int64) {
        waiting.removeAll { $0.job.sessionID == sessionID }
        if running?.job.sessionID == sessionID { running?.task.cancel() }
    }

    /// Drops every job that waits and cancels the one that runs.
    func cancelAll() {
        waiting = []
        running?.task.cancel()
    }

    private func pump() {
        guard running == nil, !waiting.isEmpty else { return }
        let (job, work) = waiting.removeFirst()
        let task = Task { [weak self] in
            await work()
            self?.finished(job)
        }
        running = (job, task)
    }

    private func finished(_ job: Job) {
        if running?.job == job { running = nil }
        pump()
    }
}
