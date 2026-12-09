// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoAI
import LeanMemoCore
import LeanMemoUI
import Observation

/// The question that was asked in the Library and what became of it. One question, one answer: nothing is kept after the window closes.
@MainActor @Observable
final class AskModel {
    private(set) var phase = AskState.Phase.empty
    private(set) var question = ""
    private(set) var scope = AskScope.allMeetings
    private(set) var focusRequest = 0

    @ObservationIgnored private let ai: @MainActor () -> ConnectedAI?
    @ObservationIgnored private var store: SessionStore?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(ai: @escaping @MainActor () -> ConnectedAI?) {
        self.ai = ai
    }

    func setStore(_ store: SessionStore?) {
        reset()
        self.store = store
    }

    func requestFocus() {
        focusRequest += 1
    }

    /// Asks `question`. A question that is being answered must be cancelled first.
    func ask(_ question: String, in scope: AskScope) {
        guard phase != .asking, let store, let connected = ai() else { return }
        self.question = question
        self.scope = scope
        phase = .asking
        task = Task { [weak self] in
            do {
                let statements = try await Asker(provider: connected.provider, store: store).ask(question, in: scope)
                guard !Task.isCancelled else { return }
                self?.phase = statements.isEmpty ? .nothingFound : .answered(statements, connected.source)
            } catch is CancellationError {
                return
            } catch let error as AIError {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error)
            } catch {
                AppLog.app.error("asking failed: \(String(describing: error), privacy: .public)")
                guard !Task.isCancelled else { return }
                self?.phase = .failed(.badAnswer)
            }
        }
    }

    /// Stops the question that is being answered. The question stays in the field.
    func cancel() {
        guard phase == .asking else { return }
        task?.cancel()
        task = nil
        phase = .empty
    }

    /// Forgets the question and its answer.
    func reset() {
        task?.cancel()
        task = nil
        phase = .empty
        question = ""
        scope = .allMeetings
    }
}
