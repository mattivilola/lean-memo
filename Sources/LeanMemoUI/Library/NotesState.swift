// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// The views of a meeting in the Library's detail column.
public enum DetailTab: String, CaseIterable, Sendable {
    case transcript, notes, screenshots
}

/// What the app is doing to write the notes of one meeting. It lives in memory only; a meeting with neither has nothing going on.
public enum NotesActivity: Equatable, Sendable {
    case writing
    case failed(AIError)
}

/// What the Notes tab shows.
public enum NotesState: Equatable, Sendable {
    /// Whether the notes can be written again now, and what became of the last attempt.
    public enum Rewrite: Equatable, Sendable {
        case available, writing, failed(AIError)
        /// No AI is connected, or the meeting is kept from it.
        case unavailable
    }

    case notConnected
    case excluded
    /// The transcript is not ready, so there is nothing to write notes from.
    case noTranscript
    case none
    case writing
    case failed(AIError)
    case ready(SessionNotes, Rewrite)

    /// Notes that exist are always shown, also after the AI was disconnected or the meeting kept from it.
    public static func make(
        session: SessionSummary, hasTranscript: Bool, notes: SessionNotes?, activity: NotesActivity?, isConnected: Bool
    ) -> NotesState {
        if let notes {
            switch activity {
            case .writing: return .ready(notes, .writing)
            case .failed(let error): return .ready(notes, .failed(error))
            case nil: return .ready(notes, isConnected && !session.aiExcluded ? .available : .unavailable)
            }
        }
        if session.aiExcluded { return .excluded }
        if !isConnected { return .notConnected }
        if !hasTranscript { return .noTranscript }
        switch activity {
        case .writing: return .writing
        case .failed(let error): return .failed(error)
        case nil: return .none
        }
    }
}
