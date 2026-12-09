// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// What the Ask view shows: the last question and what became of it.
public struct AskState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Nothing has been asked yet.
        case empty
        case asking
        /// Nothing in the meetings answers the question.
        case nothingFound
        case failed(AIError)
        case answered([AskStatement], AISource)
    }

    public var isConnected: Bool
    public var phase: Phase
    /// The last question asked, which the field starts with when Ask is shown again.
    public var question: String
    public var scope: AskScope
    /// The selected meeting, when a question can be asked about it: it has a transcript and is not kept from the AI.
    public var meeting: SessionSummary?
    /// Changes whenever the question field should take the keyboard focus.
    public var focusRequest: Int

    public init(
        isConnected: Bool = false, phase: Phase = .empty, question: String = "", scope: AskScope = .allMeetings,
        meeting: SessionSummary? = nil, focusRequest: Int = 0
    ) {
        self.isConnected = isConnected
        self.phase = phase
        self.question = question
        self.scope = scope
        self.meeting = meeting
        self.focusRequest = focusRequest
    }
}
