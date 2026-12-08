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
            #expect(model.sections.flatMap(\.rows).map(\.title) == ["Beta"])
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
            #expect(model.sections.flatMap(\.rows).map(\.title) == ["Café planning"])
            model.setFilter("nothing")
            #expect(model.sections.isEmpty)
            #expect(model.hasSessions)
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

    @Test func aLargeLibraryOpensQuickly() async throws {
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
            let filtered = clock.measure { model.setFilter("meeting 49") }
            #expect(filtered < .milliseconds(50))
            model.close()
        }
    }
}
