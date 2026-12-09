// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
@testable import LeanMemoAI
@testable import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
final class FakeCommands: LibraryCommands {
    private(set) var renamed: [(Int64, String)] = []
    private(set) var deleted: [Int64] = []
    private(set) var exported: [Int64] = []
    private(set) var transcribed: [Int64] = []
    private(set) var shown: [Int64] = []
    var onDelete: (Int64) -> Void = { _ in }

    func rename(sessionID: Int64, to title: String) { renamed.append((sessionID, title)) }
    func delete(sessionID: Int64) {
        deleted.append(sessionID)
        onDelete(sessionID)
    }
    func showInFinder(sessionID: Int64) { shown.append(sessionID) }
    private(set) var shownScreenshots: [Int64] = []
    private(set) var openedScreenshots: [Int64] = []
    private(set) var described: [Int64] = []
    func showInFinder(screenshotID: Int64) { shownScreenshots.append(screenshotID) }
    func open(screenshotID: Int64) { openedScreenshots.append(screenshotID) }
    func describe(screenshotID: Int64) { described.append(screenshotID) }
    private(set) var exportedFormats: [SessionExport.Format] = []
    private(set) var copied: [(Int64, SessionExport.Content, CopyStyle)] = []
    func export(sessionID: Int64, as format: SessionExport.Format) {
        exported.append(sessionID)
        exportedFormats.append(format)
    }
    func copy(sessionID: Int64, content: SessionExport.Content, style: CopyStyle) { copied.append((sessionID, content, style)) }
    func transcribeAgain(sessionID: Int64) { transcribed.append(sessionID) }
    private(set) var notesWritten: [Int64] = []
    private(set) var excluded: [(Int64, Bool)] = []
    func writeNotes(sessionID: Int64) { notesWritten.append(sessionID) }
    func setAIExcluded(_ isExcluded: Bool, for sessionID: Int64) { excluded.append((sessionID, isExcluded)) }
    private(set) var settingsShown: [SettingsPane?] = []
    func showSettings(_ pane: SettingsPane?) { settingsShown.append(pane) }
    func showAbout() {}
    var canCheckForUpdates: Bool { false }
    func checkForUpdates() {}
    func quit() {}
}

@MainActor
@Suite(.serialized) struct LibraryModelTests {
    @MainActor private struct Fixture {
        let store: SessionStore
        let commands = FakeCommands()
        let defaults: UserDefaults
        let root: URL

        func model(ai: @escaping @MainActor () -> ConnectedAI? = { nil }) -> LibraryModel {
            LibraryModel(store: store, commands: commands, defaults: defaults, ai: ai)
        }

        /// Gives a session a finished transcript.
        func transcribe(_ id: Int64, _ texts: String...) throws {
            let segments = texts.enumerated().map { index, text in
                Segment(sessionID: id, track: .system, startMs: index * 10_000, endMs: index * 10_000 + 4_000, text: text, language: "en")
            }
            try store.saveTranscript(for: id, segments: segments, language: "en", model: "m")
        }

        func notes(_ id: Int64, _ summary: String = "Summary") -> SessionNotes {
            SessionNotes(
                sessionID: id, content: NotesContent(summary: summary, decisions: [], actionItems: [], openQuestions: []), model: "gpt-6-luna",
                endpointHost: "api.openai.com", isLocal: false, createdAt: Date(timeIntervalSince1970: 1_796_738_400))
        }

        func session(_ title: String, at offset: TimeInterval, audio: Bool = true, finished: Bool = true) throws -> Int64 {
            let session = try store.createSession(
                kind: .meeting, appID: "zoom", appName: "Zoom", title: title, startedAt: Date(timeIntervalSince1970: 1_796_738_400 + offset),
                calendar: .current)
            let id = try #require(session.id)
            if audio {
                let url = store.storage.url(forRelativePath: session.folderPath).appending(path: "audio.caf")
                try writeAudio(to: url)
                try store.setAudioFile("audio.caf", for: id)
            }
            if finished { try store.finishSession(id: id, endedAt: Date(timeIntervalSince1970: 1_796_738_400 + offset + 60)) }
            return id
        }

        func writeAudio(to url: URL) throws {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
            buffer.frameLength = 48_000
            try file.write(from: buffer)
        }
    }

    private func withFixture(_ body: (Fixture) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LeanMemoAppTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "LeanMemoLibraryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        try await body(Fixture(store: store, defaults: defaults, root: root))
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func segment(_ track: Segment.Track, _ startMs: Int, _ text: String) -> Segment {
        Segment(sessionID: 0, track: track, startMs: startMs, endMs: startMs + 1_000, text: text, language: "en")
    }

    @Test func openingSelectsTheNewestSessionAndLoadsItsAudio() async throws {
        try await withFixture { fixture in
            _ = try fixture.session("Old", at: 0)
            let newest = try fixture.session("New", at: 10_000)
            let model = fixture.model()
            model.open(selecting: nil)
            #expect(model.selectedID == newest)
            #expect(model.hasSessions)
            #expect(model.sections.flatMap(\.rows).map(\.title) == ["New", "Old"])
            #expect(await eventually { model.playback.sessionID == newest })
            #expect(model.detail?.player == .ready)
            model.close()
        }
    }

    @Test func openingWithASessionSelectsItAndClearsTheFilter() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("Alpha", at: 0)
            _ = try fixture.session("Beta", at: 10_000)
            let model = fixture.model()
            model.open(selecting: nil)
            model.setFilter("beta")
            #expect(await eventually { model.sections.flatMap(\.rows).map(\.title) == ["Beta"] })
            model.open(selecting: first)
            #expect(model.filter.isEmpty)
            #expect(model.selectedID == first)
            #expect(model.sections.flatMap(\.rows).count == 2)
            model.close()
        }
    }

    @Test func filterMatchesTitlesIgnoringCaseAndDiacritics() async throws {
        try await withFixture { fixture in
            _ = try fixture.session("Café planning", at: 0)
            _ = try fixture.session("Budget", at: 10_000)
            let model = fixture.model()
            model.open(selecting: nil)
            model.setFilter("CAFE")
            #expect(await eventually { model.sections.flatMap(\.rows).map(\.title) == ["Café planning"] })
            model.setFilter("nothing")
            #expect(await eventually { model.sections.isEmpty })
            #expect(model.hasSessions)
            model.close()
        }
    }

    private func saveTranscript(_ fixture: Fixture, _ id: Int64, _ texts: [String]) throws {
        let segments = texts.enumerated().map { index, text in segment(index.isMultiple(of: 2) ? .microphone : .system, index * 5_000, text) }
        try fixture.store.saveTranscript(for: id, segments: segments, language: "en", model: "m")
    }

    private func visibleIDs(_ model: LibraryModel) -> [Int64] { model.sections.flatMap(\.rows).map(\.id) }

    @Test func aSearchFindsTranscriptsAndTitlesAndTheLatestTextWins() async throws {
        try await withFixture { fixture in
            let budget = try fixture.session("Budget kickoff", at: 0)
            let said = try fixture.session("Weekly call", at: 10_000)
            let other = try fixture.session("Other", at: 20_000)
            try saveTranscript(fixture, said, ["We went over the budget and the schedule", "Something else entirely"])
            try saveTranscript(fixture, other, ["Nothing relevant"])
            let model = fixture.model()
            model.open(selecting: nil)
            model.setFilter("budget")
            #expect(await eventually { visibleIDs(model) == [said, budget] })
            #expect(model.matches[said]?.count == 1)
            #expect(model.matches[said]?.firstText == "We went over the budget and the schedule")
            #expect(model.query.indexedTerms == ["budget"])
            // Typing on: the older text's answer never replaces the newer one.
            model.setFilter("budget sched")
            model.setFilter("budget schedule")
            #expect(await eventually { visibleIDs(model) == [said] })
            try await Task.sleep(for: .milliseconds(100))
            #expect(visibleIDs(model) == [said])
            #expect(model.filter == "budget schedule")
            model.close()
        }
    }

    @Test func aFilterOfOnlyShortTermsFiltersTitlesAtOnce() async throws {
        try await withFixture { fixture in
            _ = try fixture.session("Q4 plan", at: 0)
            let other = try fixture.session("Other", at: 10_000)
            try saveTranscript(fixture, other, ["q4 is mentioned here"])
            let model = fixture.model()
            model.open(selecting: nil)
            model.setFilter("q4")
            #expect(model.sections.flatMap(\.rows).map(\.title) == ["Q4 plan"])
            #expect(model.matches.isEmpty)
            model.close()
        }
    }

    @Test func noMatchesLeavesTheListEmptyAndClearingRestoresIt() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try saveTranscript(fixture, id, ["Hello there"])
            let model = fixture.model()
            model.open(selecting: nil)
            model.setFilter("zebra")
            #expect(await eventually { model.sections.isEmpty && model.query.indexedTerms == ["zebra"] })
            #expect(model.hasSessions)
            model.setFilter("")
            #expect(visibleIDs(model) == [id])
            #expect(model.matches.isEmpty)
            #expect(model.query.isEmpty)
            #expect(model.detail?.search == nil)
            model.close()
        }
    }

    @Test func theSearchRunsAgainWhenATranscriptIsSavedOrASessionIsDeleted() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 10_000)
            let model = fixture.model()
            model.open(selecting: nil)
            model.setFilter("budget")
            #expect(await eventually { model.query.indexedTerms == ["budget"] })
            #expect(model.sections.isEmpty)
            try saveTranscript(fixture, first, ["The budget is ready"])
            #expect(await eventually { visibleIDs(model) == [first] })
            try saveTranscript(fixture, second, ["Another budget"])
            #expect(await eventually { visibleIDs(model) == [second, first] })
            try fixture.store.deleteSession(id: second)
            #expect(await eventually { visibleIDs(model) == [first] })
            model.close()
        }
    }

    @Test func theSelectedTranscriptMarksItsMatchingParagraphsAndSteppingWrapsAround() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try saveTranscript(fixture, id, ["The budget is ready", "Nothing here", "Budget again", "Other words", "One more budget"])
            let model = fixture.model()
            model.open(selecting: id)
            #expect(model.detail?.search == nil)
            #expect(!model.canStepMatch)
            model.setFilter("budget")
            #expect(await eventually { model.detail?.search != nil })
            var search = try #require(model.detail?.search)
            #expect(search.terms == ["budget"])
            #expect(search.count == 3)
            #expect(search.currentIndex == 0)
            #expect(model.canStepMatch)
            model.actions.nextMatch()
            #expect(model.detail?.search?.currentIndex == 1)
            model.actions.nextMatch()
            model.actions.nextMatch()
            #expect(model.detail?.search?.currentIndex == 0)
            model.actions.previousMatch()
            search = try #require(model.detail?.search)
            #expect(search.currentIndex == 2)
            #expect(search.currentID == search.paragraphIDs[2])
            model.actions.previousMatch()
            #expect(model.detail?.search?.currentIndex == 1)
            // A new text starts again from the first match.
            model.setFilter("budget again")
            #expect(await eventually { model.detail?.search?.count == 1 })
            #expect(model.detail?.search?.currentIndex == 0)
            model.close()
        }
    }

    @Test func clearingTheFieldRemovesTheHighlightsAndTheStepper() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try saveTranscript(fixture, id, ["The budget is ready"])
            let model = fixture.model()
            model.open(selecting: id)
            model.setFilter("budget")
            #expect(await eventually { model.detail?.search != nil })
            model.setFilter("")
            #expect(model.detail?.search == nil)
            #expect(!model.canStepMatch)
            model.actions.nextMatch()
            #expect(model.detail?.search == nil)
            model.close()
        }
    }

    @Test func selectingAnotherSessionStartsFromItsFirstMatch() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 10_000)
            try saveTranscript(fixture, first, ["budget one", "budget two"])
            try saveTranscript(fixture, second, ["budget three", "budget four"])
            let model = fixture.model()
            model.open(selecting: first)
            model.setFilter("budget")
            #expect(await eventually { model.detail?.search?.count == 2 })
            model.actions.nextMatch()
            #expect(model.detail?.search?.currentIndex == 1)
            model.select(second)
            #expect(await eventually { model.detail?.search?.count == 2 })
            #expect(model.detail?.search?.currentIndex == 0)
            model.close()
        }
    }

    @Test func closingTheWindowEndsTheSearch() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try saveTranscript(fixture, id, ["The budget is ready"])
            let model = fixture.model()
            model.open(selecting: id)
            model.setFilter("budget")
            #expect(await eventually { !model.matches.isEmpty })
            model.close()
            #expect(model.filter.isEmpty)
            #expect(model.query.isEmpty)
            #expect(model.matches.isEmpty)
            model.open(selecting: nil)
            #expect(visibleIDs(model) == [id])
            model.close()
        }
    }

    @Test func aTranscriptAppearsAsSoonAsItIsSaved() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: nil)
            #expect(model.detail?.transcript == .waiting)
            try fixture.store.saveTranscript(
                for: id, segments: [segment(.microphone, 0, "Hello"), segment(.system, 5_000, "Hi")], language: "en", model: "m")
            #expect(await eventually { if case .ready = model.detail?.transcript { true } else { false } })
            if case .ready(let paragraphs) = model.detail?.transcript { #expect(paragraphs.map(\.text) == ["Hello", "Hi"]) }
            model.close()
        }
    }

    @Test func transcriptStatesFollowTheSession() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: nil)
            try fixture.store.setTranscriptStatus(.running, for: id)
            #expect(await eventually { model.detail?.transcript == .transcribing(progress: nil) })
            model.transcriptionProgress = 0.42
            #expect(model.detail?.transcript == .transcribing(progress: 0.42))
            try fixture.store.setTranscriptStatus(.failed, for: id)
            #expect(await eventually { model.detail?.transcript == .failed })
            try fixture.store.saveTranscript(for: id, segments: [], language: nil, model: "m")
            #expect(await eventually { model.detail?.transcript == .noSpeech })
            model.close()
        }
    }

    @Test func sessionsWithoutAudioOrStillRecordingHaveNoPlayer() async throws {
        try await withFixture { fixture in
            let deleted = try fixture.session("Gone", at: 0, audio: false)
            let live = try fixture.session("Live", at: 10_000, finished: false)
            let model = fixture.model()
            model.open(selecting: deleted)
            #expect(model.detail?.player == .deleted)
            model.select(live)
            #expect(model.detail?.player == .recording)
            #expect(model.detail?.transcript == .recording)
            model.close()
        }
    }

    @Test func aMissingAudioFileIsReportedAsUnreadable() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Broken", at: 0)
            let record = try #require(try fixture.store.session(id: id))
            try FileManager.default.removeItem(at: fixture.store.storage.url(forRelativePath: record.folderPath).appending(path: "audio.caf"))
            let model = fixture.model()
            model.open(selecting: id)
            #expect(await eventually { model.detail?.player == .unreadable })
            model.close()
        }
    }

    @Test func aRecordingInProgressBlocksPlayback() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            #expect(await eventually { model.playback.sessionID == id })
            model.setCapturing(true)
            #expect(!model.playback.isPlaying)
            #expect(model.detail?.player == .blocked)
            model.togglePlayback()
            #expect(!model.playback.isPlaying)
            model.setCapturing(false)
            #expect(model.detail?.player == .ready)
            model.close()
        }
    }

    @Test func deletingTheSelectedSessionSelectsItsNeighbourFirst() async throws {
        try await withFixture { fixture in
            let oldest = try fixture.session("A", at: 0)
            let middle = try fixture.session("B", at: 10_000)
            let newest = try fixture.session("C", at: 20_000)
            let model = fixture.model()
            model.open(selecting: middle)
            fixture.commands.onDelete = { id in try? fixture.store.deleteSession(id: id) }
            model.delete(middle)
            #expect(fixture.commands.deleted == [middle])
            #expect(model.selectedID == oldest)
            #expect(await eventually { model.sections.flatMap(\.rows).map(\.id) == [newest, oldest] })
            model.delete(oldest)
            #expect(model.selectedID == newest)
            model.close()
        }
    }

    @Test func closingStopsPlaybackAndObservation() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            #expect(await eventually { model.playback.sessionID == id })
            model.close()
            #expect(model.playback.sessionID == nil)
            #expect(!model.playback.isPlaying)
        }
    }

    @Test func speedIsRemembered() async throws {
        try await withFixture { fixture in
            let model = fixture.model()
            model.setSpeed(1.5)
            #expect(model.playback.speed == 1.5)
            #expect(fixture.model().playback.speed == 1.5)
        }
    }

    @Test func actionsReachTheCommands() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            let actions = model.actions
            actions.rename(id, "New name")
            actions.showInFinder(id)
            actions.export(id, .plainText)
            actions.copy(id, .notes, .markdown)
            actions.transcribeAgain(id)
            #expect(fixture.commands.renamed.map(\.1) == ["New name"])
            #expect(fixture.commands.shown == [id])
            #expect(fixture.commands.exported == [id])
            #expect(fixture.commands.exportedFormats == [.plainText])
            #expect(fixture.commands.copied.map(\.0) == [id])
            #expect(fixture.commands.copied.map(\.1) == [.notes])
            #expect(fixture.commands.copied.map(\.2) == [.markdown])
            #expect(fixture.commands.transcribed == [id])
            model.close()
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil, "speed is measured on a developer's Mac, not on a shared CI machine"))
    func aLargeLibraryOpensQuickly() async throws {
        try await withFixture { fixture in
            try fixture.store.database.writer.write { db in
                for index in 0..<5_000 {
                    var session = Session(
                        id: nil, kind: .meeting, appID: nil, appName: "Zoom", title: "Meeting \(index)",
                        startedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 3_600), endedAt: nil, status: .done,
                        folderPath: "Sessions/x\(index)", audioFile: nil, consentLineCopied: false)
                    try session.insert(db)
                }
            }
            let model = fixture.model()
            let clock = ContinuousClock()
            let elapsed = clock.measure { model.open(selecting: nil) }
            #expect(model.sections.flatMap(\.rows).count == 5_000)
            #expect(elapsed < .milliseconds(250))
            let filtered = clock.measure { model.setFilter("me") }
            #expect(filtered < .milliseconds(50))
            model.close()
        }
    }

    // MARK: Notes and Ask

    private func connectedAI(_ provider: ScriptedProvider) -> @MainActor () -> ConnectedAI? {
        { ConnectedAI(provider: provider, source: AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false)) }
    }

    @Test func theTranscriptTabIsShownFirstAndTheNotesTabCanBeChosen() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            #expect(model.state.detailTab == .transcript)
            model.actions.setTab(.notes)
            #expect(model.state.detailTab == .notes)
            model.close()
            #expect(model.state.detailTab == .transcript)
        }
    }

    @Test func theNotesStateFollowsTheConnectionTheTranscriptAndTheNotes() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0, finished: true)
            let model = fixture.model()
            model.open(selecting: id)
            #expect(model.detail?.notes == .notConnected)
            model.isAIConnected = true
            #expect(model.detail?.notes == .noTranscript)
            try fixture.transcribe(id, "Pricing is settled")
            #expect(await eventually { model.detail?.notes == NotesState.none })
            let notes = fixture.notes(id)
            try fixture.store.saveNotes(notes)
            #expect(await eventually { model.detail?.notes == .ready(notes, .available) })
            model.isAIConnected = false
            #expect(model.detail?.notes == .ready(notes, .unavailable))
            model.close()
        }
    }

    @Test func newerNotesReplaceTheOnesShown() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Hello")
            try fixture.store.saveNotes(fixture.notes(id, "First"))
            let model = fixture.model()
            model.isAIConnected = true
            model.open(selecting: id)
            #expect(model.detail?.notes == .ready(fixture.notes(id, "First"), .available))
            try fixture.store.saveNotes(fixture.notes(id, "Second"))
            #expect(await eventually { model.detail?.notes == .ready(fixture.notes(id, "Second"), .available) })
            model.close()
        }
    }

    @Test func theActivityOfTheNotesIsShown() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Hello")
            let model = fixture.model()
            model.isAIConnected = true
            model.open(selecting: id)
            model.notesActivity = [id: .writing]
            #expect(model.detail?.notes == .writing)
            model.notesActivity = [id: .failed(.rateLimited)]
            #expect(model.detail?.notes == .failed(.rateLimited))
            model.notesActivity = [:]
            #expect(model.detail?.notes == NotesState.none)
            model.close()
        }
    }

    @Test func aMeetingKeptFromTheAIShowsThatInsteadOfNotes() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Private", at: 0)
            try fixture.transcribe(id, "Hello")
            try fixture.store.setAIExcluded(true, for: id)
            let model = fixture.model()
            model.isAIConnected = true
            model.open(selecting: id)
            #expect(model.detail?.notes == .excluded)
            #expect(model.detail?.session.aiExcluded == true)
            #expect(model.state.ask.meeting == nil)
            model.close()
        }
    }

    @Test func askingAboutOneMeetingNeedsAConnectionATranscriptAndAMeetingNotKeptFromTheAI() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            #expect(model.state.ask.meeting == nil)
            #expect(!model.state.ask.isConnected)
            model.isAIConnected = true
            #expect(model.state.ask.isConnected)
            #expect(model.state.ask.meeting == nil)
            try fixture.transcribe(id, "Hello")
            #expect(await eventually { model.state.ask.meeting?.id == id })
            try fixture.store.setAIExcluded(true, for: id)
            #expect(await eventually { model.state.ask.meeting == nil })
            model.close()
        }
    }

    @Test func askReplacesTheMeetingAndTakesTheKeyboardAndClosingForgetsIt() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            #expect(!model.state.isAskShown)
            let focus = model.state.ask.focusRequest
            model.actions.setAskShown(true)
            #expect(model.state.isAskShown)
            #expect(model.state.ask.focusRequest == focus + 1)
            model.actions.setAskShown(false)
            #expect(!model.state.isAskShown)
            model.actions.setAskShown(true)
            model.close()
            #expect(!model.state.isAskShown)
        }
    }

    @Test func aQuestionIsAnsweredFromTheMeetingsAndShownWithItsSources() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Pricing is settled at the annual plan")
            let provider = ScriptedProvider { schema in
                schema == "search_terms" ? #"{"terms":["pricing"]}"# : #"{"found":true,"statements":[{"text":"Pricing is settled.","sources":[1]}]}"#
            }
            let model = fixture.model(ai: connectedAI(provider))
            model.isAIConnected = true
            model.open(selecting: id)
            model.actions.ask("What about pricing?", .allMeetings)
            #expect(model.state.ask.phase == .asking)
            #expect(model.state.ask.question == "What about pricing?")
            #expect(await eventually { model.state.ask.phase != .asking })
            guard case .answered(let statements, let source) = model.state.ask.phase else {
                Issue.record("expected an answer, got \(model.state.ask.phase)")
                return
            }
            #expect(statements.map(\.text) == ["Pricing is settled."])
            #expect(statements.first?.citations.map(\.sessionID) == [id])
            #expect(source == AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false))
            #expect(provider.calls == ["search_terms", "answer"])
            model.close()
        }
    }

    @Test func aQuestionTheMeetingsDoNotAnswerSaysSo() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Hello everyone")
            let provider = ScriptedProvider { _ in #"{"terms":["zebra"]}"# }
            let model = fixture.model(ai: connectedAI(provider))
            model.isAIConnected = true
            model.open(selecting: id)
            model.actions.ask("Where are the zebras?", .allMeetings)
            #expect(await eventually { model.state.ask.phase == .nothingFound })
            #expect(provider.calls == ["search_terms"])
            model.close()
        }
    }

    @Test func aFailedQuestionShowsTheError() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Pricing")
            let provider = ScriptedProvider { _ in throw AIError.unauthorized }
            let model = fixture.model(ai: connectedAI(provider))
            model.isAIConnected = true
            model.open(selecting: id)
            model.actions.ask("Pricing?", .meeting(id))
            #expect(await eventually { model.state.ask.phase == .failed(.unauthorized) })
            model.close()
        }
    }

    @Test func cancellingAQuestionStopsWaitingForItsAnswer() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Pricing")
            let provider = ScriptedProvider(delay: .milliseconds(300)) { schema in
                schema == "search_terms" ? #"{"terms":["pricing"]}"# : #"{"found":true,"statements":[{"text":"S","sources":[1]}]}"#
            }
            let model = fixture.model(ai: connectedAI(provider))
            model.isAIConnected = true
            model.open(selecting: id)
            model.actions.ask("Pricing?", .allMeetings)
            #expect(model.state.ask.phase == .asking)
            model.actions.cancelAsk()
            #expect(model.state.ask.phase == .empty)
            try? await Task.sleep(for: .milliseconds(800))
            #expect(model.state.ask.phase == .empty)
            model.close()
        }
    }

    @Test func disconnectingTheAICancelsTheQuestionThatIsBeingAnswered() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Pricing")
            let provider = ScriptedProvider(delay: .milliseconds(300)) { schema in
                schema == "search_terms" ? #"{"terms":["pricing"]}"# : #"{"found":true,"statements":[{"text":"S","sources":[1]}]}"#
            }
            let model = fixture.model(ai: connectedAI(provider))
            model.isAIConnected = true
            model.open(selecting: id)
            model.actions.ask("Pricing?", .allMeetings)
            #expect(model.state.ask.phase == .asking)
            model.isAIConnected = false
            #expect(model.state.ask.phase == .empty)
            #expect(model.state.ask.question == "Pricing?")
            try? await Task.sleep(for: .milliseconds(800))
            #expect(model.state.ask.phase == .empty)
            model.close()
        }
    }

    @Test func anAnswerThatWasShownStaysWhenTheAIIsDisconnected() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Pricing is settled")
            let provider = ScriptedProvider { schema in
                schema == "search_terms" ? #"{"terms":["pricing"]}"# : #"{"found":true,"statements":[{"text":"Pricing is settled.","sources":[1]}]}"#
            }
            let model = fixture.model(ai: connectedAI(provider))
            model.isAIConnected = true
            model.open(selecting: id)
            model.actions.ask("Pricing?", .allMeetings)
            #expect(await eventually { model.state.ask.phase != .asking })
            model.isAIConnected = false
            if case .answered = model.state.ask.phase {} else { Issue.record("the answer should stay, got \(model.state.ask.phase)") }
            model.close()
        }
    }

    @Test func aCitationOpensItsMeetingAtTheTranscriptAndLeavesAsk() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 10_000)
            let model = fixture.model()
            model.open(selecting: second)
            model.actions.setTab(.notes)
            model.actions.setAskShown(true)
            model.setFilter("zzz")
            model.actions.openCitation(AskCitation(sessionID: first, title: "First", date: .now, startMs: 5_000))
            #expect(model.filter.isEmpty)
            #expect(model.selectedID == first)
            #expect(!model.state.isAskShown)
            #expect(model.state.detailTab == .transcript)
            model.close()
        }
    }

    // MARK: Showing a moment in the transcript

    @Test func aCitationIntoAMeetingWithoutAudioStillShowsItsParagraph() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("First", at: 0)
            let gone = try fixture.session("Gone", at: 10_000, audio: false)
            try fixture.transcribe(gone, "Opening words", "Pricing is settled", "Closing words")
            let model = fixture.model()
            model.open(selecting: first)
            model.actions.setTab(.notes)
            model.actions.openCitation(AskCitation(sessionID: gone, title: "Gone", date: .now, startMs: 10_000))
            #expect(model.selectedID == gone)
            #expect(model.state.detailTab == .transcript)
            #expect(model.detail?.player == .deleted)
            let reveal = try #require(model.state.reveal)
            #expect(reveal.startMs == 10_000)
            guard case .ready(let paragraphs) = model.detail?.transcript else {
                Issue.record("expected the transcript, got \(String(describing: model.detail?.transcript))")
                return
            }
            #expect(reveal.paragraph(in: paragraphs)?.text == "Pricing is settled")
            #expect(!model.playback.isPlaying)
            model.close()
        }
    }

    @Test func aTimeInTheNotesShowsItsParagraphAndPlaysFromThereWhenTheAudioIsReady() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Opening words", "Pricing is settled")
            let model = fixture.model()
            // The audio plays into the test, not the speakers.
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
            try model.player.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
            model.isAIConnected = true
            model.open(selecting: id)
            #expect(await eventually { model.playback.sessionID == id })
            model.actions.setTab(.notes)
            model.actions.revealInTranscript(500)
            #expect(model.state.detailTab == .transcript)
            #expect(model.state.reveal?.startMs == 500)
            #expect(model.playback.isPlaying)
            #expect(abs(model.playback.position - 0.5) < 0.05)
            model.close()
        }
    }

    @Test func aTimeInTheNotesOfAMeetingWithoutAudioStillShowsItsParagraph() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Gone", at: 0, audio: false)
            try fixture.transcribe(id, "Opening words", "Pricing is settled")
            let model = fixture.model()
            model.open(selecting: id)
            model.actions.setTab(.notes)
            model.actions.revealInTranscript(10_000)
            #expect(model.state.detailTab == .transcript)
            #expect(model.state.reveal?.startMs == 10_000)
            #expect(!model.playback.isPlaying)
            model.close()
        }
    }

    @Test func askingForTheSameMomentAgainIsANewRequest() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0, audio: false)
            try fixture.transcribe(id, "Opening words", "Pricing is settled")
            let model = fixture.model()
            model.open(selecting: id)
            #expect(model.state.reveal == nil)
            model.actions.revealInTranscript(10_000)
            let first = try #require(model.state.reveal)
            model.actions.revealInTranscript(10_000)
            let second = try #require(model.state.reveal)
            #expect(second.startMs == first.startMs)
            #expect(second != first)
            #expect(second.number != first.number)
            model.actions.openCitation(AskCitation(sessionID: id, title: "Call", date: .now, startMs: 10_000))
            let third = try #require(model.state.reveal)
            #expect(third.number != second.number)
            model.close()
        }
    }

    @Test func theRequestEndsWhenThePersonMovesElsewhere() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("First", at: 0, audio: false)
            let second = try fixture.session("Second", at: 10_000, audio: false)
            try fixture.transcribe(first, "One", "Two")
            try fixture.transcribe(second, "Three", "Four")
            let model = fixture.model()
            model.open(selecting: first)
            model.actions.revealInTranscript(10_000)
            model.actions.setTab(.notes)
            #expect(model.state.reveal == nil)
            model.actions.revealInTranscript(10_000)
            model.actions.setAskShown(true)
            #expect(model.state.reveal == nil)
            model.actions.setAskShown(false)
            model.actions.revealInTranscript(10_000)
            model.select(second)
            #expect(model.state.reveal == nil)
            model.actions.revealInTranscript(10_000)
            model.close()
            #expect(model.state.reveal == nil)
        }
    }

    @Test func aCitationIntoTheMeetingThatIsOpenWithAudioStillLoadingPlaysOnceItIsLoaded() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Opening words", "Pricing is settled")
            let model = fixture.model()
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
            try model.player.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
            model.open(selecting: id)
            model.actions.openCitation(AskCitation(sessionID: id, title: "Call", date: .now, startMs: 500))
            #expect(model.state.reveal?.startMs == 500)
            #expect(await eventually { model.playback.isPlaying })
            model.close()
        }
    }

    @Test func theNewActionsReachTheCommands() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            model.actions.writeNotes(id)
            model.actions.setAIExcluded(id, true)
            model.actions.showAISettings()
            #expect(fixture.commands.notesWritten == [id])
            #expect(fixture.commands.excluded.map(\.0) == [id])
            #expect(fixture.commands.excluded.map(\.1) == [true])
            #expect(fixture.commands.settingsShown == [.ai])
            model.close()
        }
    }

    // MARK: Screenshots

    /// Adds a screenshot to a session, with its text read and, when `described` is given, a description.
    @discardableResult
    private func addScreenshot(
        _ fixture: Fixture, to sessionID: Int64, seconds: Int, text: String?, described: String? = nil
    ) throws -> Int64 {
        let inserted = try fixture.store.insertScreenshot(
            Screenshot(
                sessionID: sessionID, takenAt: Date(timeIntervalSince1970: 1_796_738_400 + TimeInterval(seconds)), offsetMs: seconds * 1_000,
                relativePath: "shot-\(seconds)-\(UUID().uuidString).heic", width: 100, height: 50, displayName: "D", text: text,
                textStatus: text == nil ? .pending : .done))
        let id = try #require(inserted.id)
        if let described {
            try fixture.store.saveDescription(
                ScreenshotDescription(kind: .slide, app: nil, title: "Slide", description: described, people: [], companies: [], keywords: []),
                source: AISource(model: "m", host: "h", isLocal: false), at: .now, for: id)
        }
        return id
    }

    @Test func theScreenshotsTabListsTheScreenshotsOfTheSelectedMeetingInOrder() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let other = try fixture.session("Other", at: 10_000)
            let late = try addScreenshot(fixture, to: id, seconds: 90, text: "Late")
            let early = try addScreenshot(fixture, to: id, seconds: 5, text: nil)
            try addScreenshot(fixture, to: other, seconds: 1, text: "Other")
            let model = fixture.model()
            model.open(selecting: id)
            let cards = try #require(model.detail?.screenshots.cards)
            #expect(cards.map(\.id) == [early, late])
            #expect(cards.map(\.url) == cards.map { fixture.store.storage.url(forRelativePath: $0.screenshot.relativePath) })
            #expect(cards.allSatisfy { $0.activity == nil && !$0.isMatch })
            model.actions.setTab(.screenshots)
            #expect(model.state.detailTab == .screenshots)
            model.actions.select(other)
            #expect(model.detail?.screenshots.cards.count == 1)
            model.close()
        }
    }

    @Test func aScreenshotThatIsStoredWhileTheMeetingIsOpenAppears() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0, finished: false)
            let model = fixture.model()
            model.open(selecting: id)
            #expect(model.detail?.screenshots.cards.isEmpty == true)
            let shot = try addScreenshot(fixture, to: id, seconds: 5, text: nil)
            #expect(await eventually { model.detail?.screenshots.cards.map(\.id) == [shot] })
            try fixture.store.saveDescription(
                ScreenshotDescription(kind: .chat, app: nil, title: nil, description: "A chat.", people: [], companies: [], keywords: []),
                source: AISource(model: "m", host: "h", isLocal: false), at: .now, for: shot)
            #expect(await eventually { model.detail?.screenshots.cards.first?.screenshot.description?.description == "A chat." })
            model.close()
        }
    }

    @Test func descriptionsCanBeAskedForWhileAnAIIsConnectedAndTheMeetingIsNotKeptFromIt() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try addScreenshot(fixture, to: id, seconds: 5, text: "x")
            let model = fixture.model()
            model.open(selecting: id)
            #expect(model.detail?.screenshots.canDescribe == false)
            model.isAIConnected = true
            #expect(model.detail?.screenshots.canDescribe == true)
            try fixture.store.setAIExcluded(true, for: id)
            #expect(await eventually { model.detail?.screenshots.canDescribe == false })
            model.close()
        }
    }

    @Test func whatIsGoingOnWithADescriptionReachesItsCard() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let shot = try addScreenshot(fixture, to: id, seconds: 5, text: "x")
            let other = try addScreenshot(fixture, to: id, seconds: 9, text: "y")
            let model = fixture.model()
            model.open(selecting: id)
            model.descriptionActivity = [shot: .describing, other: .failed(.rateLimited)]
            #expect(model.detail?.screenshots.cards.map(\.activity) == [.describing, .failed(.rateLimited)])
            model.descriptionActivity = [:]
            #expect(model.detail?.screenshots.cards.allSatisfy { $0.activity == nil } == true)
            model.close()
        }
    }

    @Test func aSearchFindsMeetingsByTheirScreenshotsAndMarksTheMatchingOnes() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("Alpha", at: 0)
            let second = try fixture.session("Beta", at: 10_000)
            let third = try fixture.session("Gamma", at: 20_000)
            try fixture.transcribe(second, "Nothing about it")
            let shot = try addScreenshot(fixture, to: first, seconds: 30, text: nil, described: "A chart of quarterly revenue.")
            try addScreenshot(fixture, to: first, seconds: 60, text: "Something else")
            try fixture.transcribe(third, "The revenue grew")
            let model = fixture.model()
            model.open(selecting: first)
            model.setFilter("revenue")
            #expect(await eventually { Set(model.sections.flatMap(\.rows).map(\.id)) == [first, third] })
            #expect(model.screenshotMatches[first]?.firstScreenshotID == shot)
            #expect(model.screenshotMatches[first]?.count == 1)
            #expect(model.matches[first] == nil && model.matches[third] != nil && model.screenshotMatches[third] == nil)
            let cards = try #require(model.detail?.screenshots.cards)
            #expect(cards.map(\.isMatch) == [true, false])
            #expect(model.detail?.screenshots.matchCount == 1)
            #expect(model.state.screenshotMatches == model.screenshotMatches)
            model.setFilter("")
            #expect(await eventually { model.screenshotMatches.isEmpty })
            #expect(model.detail?.screenshots.matchCount == 0)
            model.close()
        }
    }

    @Test func aCitationOfAScreenshotOpensItsMeetingAtTheScreenshotsTab() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 10_000)
            let shot = try addScreenshot(fixture, to: first, seconds: 5, text: "x")
            let model = fixture.model()
            model.open(selecting: second)
            model.actions.setAskShown(true)
            model.setFilter("zzz")
            model.actions.openCitation(AskCitation(sessionID: first, title: "First", date: .now, startMs: 5_000, screenshotID: shot))
            #expect(model.filter.isEmpty)
            #expect(model.selectedID == first)
            #expect(!model.state.isAskShown)
            #expect(model.state.detailTab == .screenshots)
            #expect(model.state.screenshotReveal?.screenshotID == shot)
            #expect(model.state.reveal == nil)
            #expect(model.detail?.screenshots.cards.map(\.id) == [shot])
            model.close()
        }
    }

    @Test func askingForTheSameScreenshotAgainIsANewRequest() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let shot = try addScreenshot(fixture, to: id, seconds: 5, text: "x")
            let model = fixture.model()
            model.open(selecting: id)
            let citation = AskCitation(sessionID: id, title: "Call", date: .now, startMs: 5_000, screenshotID: shot)
            model.actions.openCitation(citation)
            let first = try #require(model.state.screenshotReveal)
            model.actions.openCitation(citation)
            let second = try #require(model.state.screenshotReveal)
            #expect(second.screenshotID == first.screenshotID && second.number != first.number)
            model.close()
        }
    }

    @Test func theScreenshotRequestEndsWhenThePersonMovesElsewhere() async throws {
        try await withFixture { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 10_000)
            let shot = try addScreenshot(fixture, to: first, seconds: 5, text: "x")
            let model = fixture.model()
            model.open(selecting: first)
            let citation = AskCitation(sessionID: first, title: "First", date: .now, startMs: 5_000, screenshotID: shot)
            model.actions.openCitation(citation)
            model.actions.setTab(.notes)
            #expect(model.state.screenshotReveal == nil)
            model.actions.openCitation(citation)
            model.actions.select(second)
            #expect(model.state.screenshotReveal == nil)
            model.actions.openCitation(citation)
            model.actions.setAskShown(true)
            #expect(model.state.screenshotReveal == nil)
            model.actions.setAskShown(false)
            model.actions.openCitation(citation)
            model.close()
            #expect(model.state.screenshotReveal == nil)
        }
    }

    @Test func aCitationOfAParagraphDoesNotRevealAScreenshot() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            try fixture.transcribe(id, "Opening words", "Pricing is settled")
            let model = fixture.model()
            model.open(selecting: id)
            model.actions.openCitation(AskCitation(sessionID: id, title: "Call", date: .now, startMs: 10_000))
            #expect(model.state.detailTab == .transcript)
            #expect(model.state.screenshotReveal == nil)
            #expect(model.state.reveal?.startMs == 10_000)
            model.close()
        }
    }

    @Test func theScreenshotActionsReachTheCommands() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Call", at: 0)
            let model = fixture.model()
            model.open(selecting: id)
            model.actions.openScreenshot(11)
            model.actions.showScreenshotInFinder(12)
            model.actions.describeScreenshot(13)
            model.actions.showRecordingSettings()
            #expect(fixture.commands.openedScreenshots == [11])
            #expect(fixture.commands.shownScreenshots == [12])
            #expect(fixture.commands.described == [13])
            #expect(fixture.commands.settingsShown == [.recording])
            model.close()
        }
    }
}
