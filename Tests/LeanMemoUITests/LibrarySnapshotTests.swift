// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import SwiftUI
import Testing
@testable import LeanMemoUI

private let snapshotDirectory = ProcessInfo.processInfo.environment["LEANMEMO_UI_SNAPSHOTS"]

@MainActor
@Suite(.enabled(if: snapshotDirectory != nil)) struct LibrarySnapshotTests {
    private typealias Fixtures = LibraryFixtures

    private func idle() -> PlaybackState {
        PlaybackState(sessionID: Fixtures.planning.id, position: 0, duration: 2_520, paragraphs: Fixtures.paragraphs)
    }

    private func playing() -> PlaybackState {
        PlaybackState(
            sessionID: Fixtures.planning.id, isPlaying: true, position: 66, duration: 2_520, speed: 1.25, balance: .both,
            paragraphs: Fixtures.paragraphs)
    }

    private func cases() -> [(name: String, state: LibraryState, playback: PlaybackState, languages: [String])] {
        let none = PlaybackState(sessionID: 7, duration: 2_520)
        return [
            ("main", Fixtures.state(), idle(), ["en", "fi", "es"]),
            ("playing", Fixtures.state(), playing(), ["en"]),
            ("playing-me-only", Fixtures.state(), PlaybackState(sessionID: 7, isPlaying: true, position: 66, duration: 2_520, speed: 1.5, balance: .me, paragraphs: Fixtures.paragraphs), ["en"]),
            ("transcribing", Fixtures.state(selected: Fixtures.sessions[5], transcript: .transcribing(progress: 0.42)), none, ["en", "fi"]),
            ("transcribing-unknown", Fixtures.state(selected: Fixtures.sessions[5], transcript: .transcribing(progress: nil)), none, ["en"]),
            ("waiting", Fixtures.state(transcript: .waiting), none, ["en", "fi"]),
            ("failed", Fixtures.state(selected: Fixtures.sessions[1]), none, ["en", "fi", "es"]),
            ("no-speech", Fixtures.state(transcript: .noSpeech), none, ["en"]),
            ("not-transcribed", Fixtures.state(transcript: .notTranscribed), none, ["en"]),
            ("recording", Fixtures.state(selected: Fixtures.sessions[0], player: .recording), none, ["en", "fi"]),
            ("interrupted", Fixtures.state(selected: Fixtures.sessions[3]), none, ["en"]),
            ("context", Fixtures.state(
                selected: Fixtures.planningInValencia,
                attendees: ["Anna Virtanen", "Jorge Ruiz", "Mia Lindqvist", "Sam Okafor", "Lee Chen"]), idle(), ["en", "fi", "es"]),
            ("context-event-place", Fixtures.state(selected: Fixtures.planningInARoom, attendees: ["Anna Virtanen", "Jorge Ruiz"]), idle(), ["en"]),
            ("audio-deleted", Fixtures.state(selected: Fixtures.sessions[6], player: .deleted), none, ["en", "fi", "es"]),
            ("playback-blocked", Fixtures.state(player: .blocked), none, ["en"]),
            ("nothing-selected", Fixtures.state(selected: nil), none, ["en"]),
            ("empty", Fixtures.state(selected: nil, rows: []), none, ["en", "fi", "es"]),
            ("no-matches", Fixtures.state(selected: nil, filter: "xyz"), none, ["en", "fi"]),
            ("filtered", Fixtures.state(selected: Fixtures.sessions[2], filter: "pla"), none, ["en"]),
            ("search", Fixtures.searchState(filter: "budget", currentMatch: 1), none, ["en", "fi", "es"]),
            ("search-first-match", Fixtures.searchState(filter: "budget"), none, ["en"]),
            ("search-two-terms", Fixtures.searchState(filter: "budget q1"), none, ["en"]),
            ("search-title-only", Fixtures.searchState(filter: "kickoff", selected: Fixtures.sessions[7]), PlaybackState(sessionID: 2, duration: 2_100), ["en", "fi"]),
            ("search-no-matches", Fixtures.searchState(filter: "zebra", selected: nil), none, ["en", "fi", "es"]),
            ("notes", Fixtures.state(tab: .notes, notes: .ready(Fixtures.notes, .available)), idle(), ["en", "fi", "es"]),
            ("notes-local", Fixtures.state(tab: .notes, notes: .ready(Fixtures.localNotes, .available)), idle(), ["en"]),
            ("notes-writing-again", Fixtures.state(tab: .notes, notes: .ready(Fixtures.notes, .writing)), idle(), ["en"]),
            ("notes-rewrite-failed", Fixtures.state(tab: .notes, notes: .ready(Fixtures.notes, .failed(.rateLimited))), idle(), ["en"]),
            ("notes-not-connected", Fixtures.state(tab: .notes, notes: .notConnected), idle(), ["en", "fi", "es"]),
            ("notes-none", Fixtures.state(tab: .notes, notes: .none), idle(), ["en", "fi", "es"]),
            ("notes-writing", Fixtures.state(tab: .notes, notes: .writing), idle(), ["en", "fi", "es"]),
            ("notes-failed", Fixtures.state(tab: .notes, notes: .failed(.unauthorized)), idle(), ["en", "fi", "es"]),
            ("notes-excluded", Fixtures.state(tab: .notes, notes: .excluded), idle(), ["en", "fi", "es"]),
            ("notes-no-transcript", Fixtures.state(selected: Fixtures.sessions[1], tab: .notes, notes: .noTranscript), none, ["en"]),
            ("notes-plain", Fixtures.state(tab: .notes, notes: .ready(Fixtures.plainNotes, .available)), idle(), ["en"]),
            ("screenshots", Fixtures.state(tab: .screenshots, screenshots: Fixtures.screenshotsState()), idle(), ["en", "fi", "es"]),
            ("screenshots-states", Fixtures.state(
                tab: .screenshots,
                screenshots: Fixtures.screenshotsState(
                    Array(Fixtures.describedScreenshots.prefix(1)) + Fixtures.undescribedScreenshots, activity: [104: .describing, 105: .failed(.rateLimited)])),
                idle(), ["en", "fi", "es"]),
            ("screenshots-not-connected", Fixtures.state(
                tab: .screenshots, screenshots: Fixtures.screenshotsState(Fixtures.undescribedScreenshots, canDescribe: false)), idle(), ["en", "fi", "es"]),
            ("screenshots-none", Fixtures.state(tab: .screenshots, screenshots: Fixtures.screenshotsState([])), idle(), ["en", "fi", "es"]),
            ("screenshots-search", Fixtures.searchState(
                filter: "pricing", tab: .screenshots, screenshots: Fixtures.screenshotsState(terms: ["pricing"]),
                screenshotMatches: [7: ScreenshotMatch(count: 2, firstScreenshotID: 101, firstOffsetMs: 3_000, text: "Pricing page: waiting for a final number")]),
                idle(), ["en", "fi", "es"]),
            ("search-screenshot-snippet", Fixtures.searchState(
                filter: "budget",
                screenshotMatches: [8: ScreenshotMatch(count: 1, firstScreenshotID: 1, firstOffsetMs: 12_000, text: "Budget overview by quarter")]),
                idle(), ["en", "fi", "es"]),
            ("ask-not-connected", Fixtures.askState(connected: false), none, ["en", "fi", "es"]),
            ("ask-empty", Fixtures.askState(), none, ["en", "fi", "es"]),
            ("ask-asking", Fixtures.askState(phase: .asking, question: "What did we decide about pricing?"), none, ["en", "fi"]),
            ("ask-answer", Fixtures.askState(phase: Fixtures.answer, question: "What did we decide about pricing?"), none, ["en", "fi", "es"]),
            ("ask-answer-meeting", Fixtures.askState(phase: Fixtures.answer, question: "What did we decide about pricing?", scope: .meeting(7)), none, ["en"]),
            ("ask-nothing-found", Fixtures.askState(phase: .nothingFound, question: "Who booked the venue?"), none, ["en", "fi", "es"]),
            ("ask-failed", Fixtures.askState(phase: .failed(.offline), question: "What did we decide about pricing?"), none, ["en", "fi", "es"]),
        ]
    }

    @Test func renderLibrary() throws {
        Fixtures.installDemoPictures()
        for (name, state, given, languages) in cases() {
            let playback = given.sessionID == state.selectedID ? given : PlaybackState(sessionID: state.selectedID, duration: state.detail?.session.duration ?? 0)
            for language in languages {
                for scheme in [ColorScheme.light, .dark] {
                    let view = LibraryView(state: state, actions: Fixtures.noActions, playback: playback)
                        .frame(width: LibraryView.defaultSize.width, height: LibraryView.defaultSize.height)
                    try SnapshotRenderer.render(view, to: snapshotDirectory, as: "library-\(name)-\(scheme == .dark ? "dark" : "light")-\(language).png", scheme: scheme, language: language, asActiveWindow: true)
                }
            }
        }
    }
}
