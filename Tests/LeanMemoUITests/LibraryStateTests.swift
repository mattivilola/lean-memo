// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Observation
import os
import Testing
@testable import LeanMemoCore
@testable import LeanMemoUI

/// A shared CI machine runs every test at once on a few slow cores, so a time limit says nothing there. GitHub Actions sets `CI`.
private let measuresSpeed = ProcessInfo.processInfo.environment["CI"] == nil

@MainActor
@Suite struct LibraryStateTests {
    private let calendar = LibraryFixtures.calendar

    @Test func sectionsGroupByDayNewestFirst() {
        let sections = LibrarySection.make(rows: LibraryFixtures.sessions, query: SearchQuery(""), calendar: calendar)
        #expect(sections.map(\.rows.count) == [4, 2, 1, 1, 1])
        #expect(sections.map(\.id) == sections.map(\.id).sorted(by: >))
        #expect(sections.flatMap(\.rows).map(\.id) == LibraryFixtures.sessions.map(\.id))
    }

    @Test func filterIgnoresCaseAndDiacriticsAndWithoutMatchesOnlyLooksAtTitles() {
        let rows = LibraryFixtures.sessions + [
            SessionSummary(id: 20, kind: .meeting, appName: "Zoom", title: "Résumé", startedAt: LibraryFixtures.now, endedAt: nil, status: .done, hasAudio: true, transcriptStatus: .done)
        ]
        #expect(LibrarySection.make(rows: rows, query: SearchQuery("resume"), calendar: calendar).flatMap(\.rows).map(\.id) == [20])
        #expect(LibrarySection.make(rows: rows, query: SearchQuery("  NOTE "), calendar: calendar).flatMap(\.rows).map(\.id) == [6, 4, 1])
        #expect(LibrarySection.make(rows: rows, query: SearchQuery("zoom"), calendar: calendar).isEmpty)
        #expect(LibrarySection.make(rows: rows, query: SearchQuery(""), calendar: calendar).flatMap(\.rows).count == rows.count)
    }

    @Test func aSessionStaysWhenItsTitleHasEveryTermOrItsTranscriptMatched() {
        let rows = LibraryFixtures.sessions
        let match = TranscriptMatch(count: 2, firstStartMs: 5_000, firstText: "The budget")
        let kept = LibrarySection.make(rows: rows, query: SearchQuery("budget kick"), matches: [7: match], calendar: calendar)
        #expect(kept.flatMap(\.rows).map(\.id) == [7, 2])
        // Terms may come in any order, and a title needs all of them.
        #expect(LibrarySection.make(rows: rows, query: SearchQuery("kickoff budget"), calendar: calendar).flatMap(\.rows).map(\.id) == [2])
        #expect(LibrarySection.make(rows: rows, query: SearchQuery("budget review"), calendar: calendar).isEmpty)
        // Without a query the matches do not narrow anything.
        #expect(LibrarySection.make(rows: rows, query: SearchQuery(""), matches: [7: match], calendar: calendar).flatMap(\.rows).count == rows.count)
    }

    @Test func transcriptMatchesKeepDayGroupingAndOrder() {
        let match = TranscriptMatch(count: 1, firstStartMs: 0, firstText: "x")
        let sections = LibrarySection.make(
            rows: LibraryFixtures.sessions, query: SearchQuery("zzz"), matches: [1: match, 5: match, 8: match, 3: match], calendar: calendar)
        #expect(sections.map(\.rows.count) == [1, 1, 1, 1])
        #expect(sections.flatMap(\.rows).map(\.id) == [8, 5, 3, 1])
        #expect(sections.map(\.id) == sections.map(\.id).sorted(by: >))
    }

    @Test func searchFindsTheParagraphsThatContainEveryTerm() throws {
        let paragraphs = TranscriptParagraph.merging(LibraryFixtures.searchTranscripts[7] ?? [])
        let ids = TranscriptSearch.matchingIDs(in: paragraphs, terms: ["budget"])
        #expect(ids == [1, 2, 4, 7, 11, 12])
        #expect(TranscriptSearch.matchingIDs(in: paragraphs, terms: ["budget", "event"]).isEmpty)
        #expect(TranscriptSearch.matchingIDs(in: paragraphs, terms: ["BUDGET", "q1"]) == [7])
        let search = try #require(TranscriptSearch(terms: ["budget"], paragraphIDs: ids, currentIndex: 99))
        #expect(search.currentIndex == 5)
        #expect(search.currentID == 12)
        #expect(search.contains(7) && !search.contains(3))
        #expect(TranscriptSearch(terms: ["budget"], paragraphIDs: [], currentIndex: 0) == nil)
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

    @Test(.enabled(if: measuresSpeed, "speed is measured on a developer's Mac, not on a shared CI machine")) func buildingTheListStateForFiveThousandSessionsIsFast() {
        let start = LibraryFixtures.now
        let rows = (0..<5_000).map { index in
            SessionSummary(
                id: Int64(5_000 - index), kind: .meeting, appName: "Zoom", title: "Meeting \(index)",
                startedAt: start.addingTimeInterval(-Double(index) * 5_400), endedAt: start.addingTimeInterval(-Double(index) * 5_400 + 1_800),
                status: .done, hasAudio: true, transcriptStatus: .done)
        }
        let clock = ContinuousClock()
        var sections: [LibrarySection] = []
        let grouping = clock.measure { sections = LibrarySection.make(rows: rows, query: SearchQuery(""), calendar: calendar) }
        #expect(sections.flatMap(\.rows).count == 5_000)
        let filtering = clock.measure { sections = LibrarySection.make(rows: rows, query: SearchQuery("meeting 4"), calendar: calendar) }
        #expect(!sections.isEmpty)
        #expect(grouping < .milliseconds(50))
        #expect(filtering < .milliseconds(50))
    }

    @Test(.enabled(if: measuresSpeed, "speed is measured on a developer's Mac, not on a shared CI machine")) func buildingTheTranscriptStateForFourThousandSegmentsIsFast() throws {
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

    @Test(.enabled(if: measuresSpeed, "speed is measured on a developer's Mac, not on a shared CI machine")) func findingTheMatchingParagraphsOfFourThousandIsFast() {
        let paragraphs = (0..<4_000).map { index in
            TranscriptParagraph(
                id: Int64(index + 1), track: .microphone, startMs: index * 5_000, endMs: index * 5_000 + 4_000,
                text: "Paragraph number \(index) with a handful of ordinary words about the quarterly budget in it, and some more to make it longer.")
        }
        var ids: [Int64] = []
        let elapsed = ContinuousClock().measure { ids = TranscriptSearch.matchingIDs(in: paragraphs, terms: ["BUDGET", "ordinary"]) }
        #expect(ids.count == 4_000)
        #expect(elapsed < .milliseconds(150))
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

    @Test func aRevealedMomentIsInTheParagraphThatStartsThereOrTheLastOneBeforeIt() {
        func paragraph(_ id: Int64, _ track: Segment.Track, _ start: Int, _ end: Int) -> TranscriptParagraph {
            TranscriptParagraph(id: id, track: track, startMs: start, endMs: end, text: "Text \(id)")
        }
        // The two sides talk over each other, so the paragraph that starts last before a moment is not always the one it is in.
        let paragraphs = [paragraph(1, .microphone, 10_000, 16_000), paragraph(2, .system, 12_000, 20_000), paragraph(3, .microphone, 30_000, 33_000)]
        func found(_ ms: Int) -> Int64? { TranscriptReveal(startMs: ms, number: 1).paragraph(in: paragraphs)?.id }
        #expect(found(10_000) == 1)
        #expect(found(12_000) == 2)
        #expect(found(30_000) == 3)
        #expect(found(25_000) == 2)
        #expect(found(500) == 1)
        #expect(found(99_000) == 3)
        #expect(TranscriptReveal(startMs: 1_000, number: 1).paragraph(in: []) == nil)
    }

    private struct TestFailure: Error {}
}
