// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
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
    func exportMarkdown(sessionID: Int64) { exported.append(sessionID) }
    func transcribeAgain(sessionID: Int64) { transcribed.append(sessionID) }
    func showSettings(_ pane: SettingsPane?) {}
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

        func model() -> LibraryModel { LibraryModel(store: store, commands: commands, defaults: defaults) }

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
            actions.exportMarkdown(id)
            actions.transcribeAgain(id)
            #expect(fixture.commands.renamed.map(\.1) == ["New name"])
            #expect(fixture.commands.shown == [id])
            #expect(fixture.commands.exported == [id])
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
}
