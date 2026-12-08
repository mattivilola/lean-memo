// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Observation
import os
import Testing
@testable import LeanMemoCore
@testable import LeanMemoUI

@MainActor
@Suite struct LibraryStateTests {
    private let calendar = LibraryFixtures.calendar

    @Test func sectionsGroupByDayNewestFirst() {
        let sections = LibrarySection.make(rows: LibraryFixtures.sessions, filter: "", calendar: calendar)
        #expect(sections.map(\.rows.count) == [4, 2, 1, 1, 1])
        #expect(sections.map(\.id) == sections.map(\.id).sorted(by: >))
        #expect(sections.flatMap(\.rows).map(\.id) == LibraryFixtures.sessions.map(\.id))
    }

    @Test func filterIgnoresCaseAndDiacriticsAndOnlyLooksAtTitles() {
        let rows = LibraryFixtures.sessions + [
            SessionSummary(id: 20, kind: .meeting, appName: "Zoom", title: "Résumé", startedAt: LibraryFixtures.now, endedAt: nil, status: .done, hasAudio: true, transcriptStatus: .done)
        ]
        #expect(LibrarySection.make(rows: rows, filter: "resume", calendar: calendar).flatMap(\.rows).map(\.id) == [20])
        #expect(LibrarySection.make(rows: rows, filter: "  NOTE ", calendar: calendar).flatMap(\.rows).map(\.id) == [6, 4, 1])
        #expect(LibrarySection.make(rows: rows, filter: "zoom", calendar: calendar).isEmpty)
        #expect(LibrarySection.make(rows: rows, filter: "", calendar: calendar).flatMap(\.rows).count == rows.count)
    }

    @Test func transcriptStateFollowsTheSession() {
        func state(_ status: Session.TranscriptStatus, sessionStatus: Session.Status = .done, segments: [Segment] = [], progress: Double? = nil) -> TranscriptState {
            let session = SessionSummary(
                id: 1, kind: .meeting, appName: nil, title: "t", startedAt: LibraryFixtures.now, endedAt: nil, status: sessionStatus, hasAudio: true,
                transcriptStatus: status)
            return TranscriptState(session: session, segments: segments, progress: progress)
        }
        #expect(state(.pending, sessionStatus: .recording) == .recording)
        #expect(state(.pending) == .waiting)
        #expect(state(.none) == .notTranscribed)
        #expect(state(.running, progress: 0.4) == .transcribing(progress: 0.4))
        #expect(state(.running, progress: 7) == .transcribing(progress: 1))
        #expect(state(.running) == .transcribing(progress: nil))
        #expect(state(.failed) == .failed)
        #expect(state(.done) == .noSpeech)
        if case .ready(let paragraphs) = state(.done, segments: LibraryFixtures.segments) { #expect(paragraphs.count == 11) } else { Issue.record("not ready") }
    }

    @Test func buildingTheListStateForFiveThousandSessionsIsFast() {
        let start = LibraryFixtures.now
        let rows = (0..<5_000).map { index in
            SessionSummary(
                id: Int64(5_000 - index), kind: .meeting, appName: "Zoom", title: "Meeting \(index)",
                startedAt: start.addingTimeInterval(-Double(index) * 5_400), endedAt: start.addingTimeInterval(-Double(index) * 5_400 + 1_800),
                status: .done, hasAudio: true, transcriptStatus: .done)
        }
        let clock = ContinuousClock()
        var sections: [LibrarySection] = []
        let grouping = clock.measure { sections = LibrarySection.make(rows: rows, filter: "", calendar: calendar) }
        #expect(sections.flatMap(\.rows).count == 5_000)
        let filtering = clock.measure { sections = LibrarySection.make(rows: rows, filter: "meeting 4", calendar: calendar) }
        #expect(!sections.isEmpty)
        #expect(grouping < .milliseconds(50))
        #expect(filtering < .milliseconds(50))
    }

    @Test func buildingTheTranscriptStateForFourThousandSegmentsIsFast() throws {
        let segments = (0..<4_000).map { index in
            Segment(
                id: Int64(index + 1), sessionID: 1, track: index % 3 == 0 ? .system : .microphone, startMs: index * 2_700, endMs: index * 2_700 + 2_000,
                text: "Segment number \(index) with a handful of ordinary words in it.", language: "en")
        }
        let session = LibraryFixtures.planning
        var state = TranscriptState.recording
        let elapsed = ContinuousClock().measure { state = TranscriptState(session: session, segments: segments, progress: nil) }
        guard case .ready(let paragraphs) = state else { throw TestFailure() }
        #expect(paragraphs.count > 1_000)
        #expect(elapsed < .milliseconds(50))
    }

    @Test func playbackFollowsTheParagraphBeingPlayed() {
        let paragraphs = LibraryFixtures.paragraphs
        let playback = PlaybackState(sessionID: 7, paragraphs: paragraphs)
        #expect(playback.currentParagraphID == nil)
        playback.update(sessionID: 7, isPlaying: true, position: 0, duration: 2_520)
        #expect(playback.currentParagraphID == paragraphs[0].id)
        playback.update(sessionID: 7, isPlaying: true, position: 66.5, duration: 2_520)
        #expect(playback.currentParagraphID == paragraphs.first { $0.startMs <= 66_500 && 66_500 < $0.endMs + 1 }?.id)
        playback.update(sessionID: 7, isPlaying: false, position: 2_000, duration: 2_520)
        #expect(playback.currentParagraphID == paragraphs.last?.id)
        playback.update(sessionID: nil, isPlaying: false, position: 0, duration: 0)
        #expect(playback.currentParagraphID == nil)
    }

    @Test func playbackChangesTheCurrentParagraphOnlyWhenItMoves() {
        let playback = PlaybackState(sessionID: 7, paragraphs: LibraryFixtures.paragraphs)
        let changes = OSAllocatedUnfairLock(initialState: 0)
        func track() {
            withObservationTracking { _ = playback.currentParagraphID } onChange: { changes.withLock { $0 += 1 } }
        }
        playback.update(sessionID: 7, isPlaying: true, position: 11, duration: 2_520)
        track()
        playback.update(sessionID: 7, isPlaying: true, position: 12, duration: 2_520)
        playback.update(sessionID: 7, isPlaying: true, position: 13, duration: 2_520)
        #expect(changes.withLock { $0 } == 0)
        playback.update(sessionID: 7, isPlaying: true, position: 30, duration: 2_520)
        #expect(changes.withLock { $0 } == 1)
    }

    private struct TestFailure: Error {}
}
