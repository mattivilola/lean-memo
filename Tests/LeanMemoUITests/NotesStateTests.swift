// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import LeanMemoCore
import Testing
@testable import LeanMemoUI

@Suite struct NotesStateTests {
    private let notes = LibraryFixtures.notes
    private var session: SessionSummary { LibraryFixtures.planning }
    private var excluded: SessionSummary {
        var session = LibraryFixtures.planning
        session.aiExcluded = true
        return session
    }

    private func make(
        _ session: SessionSummary, transcript: Bool = true, notes: SessionNotes? = nil, activity: NotesActivity? = nil, connected: Bool = true
    ) -> NotesState {
        NotesState.make(session: session, hasTranscript: transcript, notes: notes, activity: activity, isConnected: connected)
    }

    @Test func aMeetingWithATranscriptAndAConnectionWaitsForNotes() {
        #expect(make(session) == .none)
    }

    @Test func withoutAConnectionThereIsNothingToWriteWith() {
        #expect(make(session, connected: false) == .notConnected)
    }

    @Test func aMeetingWithoutATranscriptHasNothingToWriteFrom() {
        #expect(make(session, transcript: false) == .noTranscript)
    }

    @Test func aMeetingKeptFromTheAISaysSoBeforeAnythingElse() {
        #expect(make(excluded) == .excluded)
        #expect(make(excluded, transcript: false, connected: false) == .excluded)
    }

    @Test func theWorkAndItsFailureAreShown() {
        #expect(make(session, activity: .writing) == .writing)
        #expect(make(session, activity: .failed(.offline)) == .failed(.offline))
    }

    @Test func notesThatExistAreAlwaysShown() {
        #expect(make(session, notes: notes) == .ready(notes, .available))
        #expect(make(session, notes: notes, connected: false) == .ready(notes, .unavailable))
        #expect(make(excluded, notes: notes) == .ready(notes, .unavailable))
        #expect(make(session, transcript: false, notes: notes) == .ready(notes, .available))
    }

    @Test func writingNotesAgainShowsTheOldOnesWithTheWorkOrTheFailure() {
        #expect(make(session, notes: notes, activity: .writing) == .ready(notes, .writing))
        #expect(make(session, notes: notes, activity: .failed(.rateLimited)) == .ready(notes, .failed(.rateLimited)))
    }
}
