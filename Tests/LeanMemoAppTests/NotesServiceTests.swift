// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import LeanMemoAI
@testable import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
@Suite(.serialized) struct NotesServiceTests {
    @MainActor private final class Fixture {
        let store: SessionStore
        let settings: AppSettings
        let service: NotesService
        let provider: ScriptedProvider
        var isConnected = true
        let root: URL
        let defaults: UserDefaults
        let suite: String

        init(provider: ScriptedProvider) throws {
            self.provider = provider
            root = FileManager.default.temporaryDirectory.appending(path: "LeanMemoNotesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            suite = "LeanMemoNotesTests-\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suite))
            settings = AppSettings(defaults: defaults)
            store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
            let source = AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false)
            var connected: (@MainActor () -> Bool)?
            service = NotesService(settings: settings, ai: { connected?() == true ? ConnectedAI(provider: provider, source: source) : nil })
            connected = { [unowned self] in isConnected }
        }

        func cleanUp() {
            service.setStore(nil)
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }

        /// A meeting that has not been transcribed yet.
        func session(_ title: String, at offset: TimeInterval = 0) throws -> Int64 {
            let session = try store.createSession(
                kind: .meeting, appID: "zoom", appName: "Zoom", title: title,
                startedAt: Date(timeIntervalSince1970: 1_796_738_400 + offset), calendar: .current)
            let id = try #require(session.id)
            try store.finishSession(id: id, endedAt: Date(timeIntervalSince1970: 1_796_738_400 + offset + 60))
            try store.setTranscriptStatus(.pending, for: id)
            return id
        }

        func transcribe(_ id: Int64) throws {
            let segments = [
                Segment(sessionID: id, track: .system, startMs: 0, endMs: 4_000, text: "Pricing is settled.", language: "en"),
                Segment(sessionID: id, track: .microphone, startMs: 10_000, endMs: 14_000, text: "I own the video.", language: "en"),
            ]
            try store.saveTranscript(for: id, segments: segments, language: "en", model: "m")
        }

        /// Starts following the library and waits until it has looked at it once.
        func follow() async -> Bool {
            service.setStore(store)
            return await eventually { service.statuses != nil }
        }
    }

    private func withFixture(provider: ScriptedProvider = ScriptedProvider(notesJSON), _ body: (Fixture) async throws -> Void) async throws {
        let fixture = try Fixture(provider: provider)
        defer { fixture.cleanUp() }
        try await body(fixture)
    }

    private static func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(300))
    }

    @Test func notesAreWrittenByThemselvesWhenATranscriptFinishes() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Weekly planning")
            #expect(await fixture.follow())
            try fixture.transcribe(id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            let notes = try #require(try fixture.store.notes(for: id))
            #expect(notes.content.summary == "The team agreed.")
            #expect(notes.model == "gpt-6-luna")
            #expect(notes.endpointHost == "api.openai.com")
            #expect(!notes.isLocal)
            #expect(await eventually { fixture.service.activity.isEmpty })
            #expect(fixture.provider.calls == ["meeting_notes"])
        }
    }

    @Test func nothingIsWrittenWhenAutomaticNotesAreOff() async throws {
        try await withFixture { fixture in
            fixture.settings.aiNotesAutomatic = false
            let id = try fixture.session("A")
            #expect(await fixture.follow())
            try fixture.transcribe(id)
            await settle()
            #expect(try fixture.store.notes(for: id) == nil)
            #expect(fixture.provider.calls.isEmpty)
        }
    }

    @Test func nothingIsWrittenWhileNoAIIsConnected() async throws {
        try await withFixture { fixture in
            fixture.isConnected = false
            let id = try fixture.session("A")
            #expect(await fixture.follow())
            try fixture.transcribe(id)
            await settle()
            #expect(try fixture.store.notes(for: id) == nil)
            #expect(fixture.provider.calls.isEmpty)
            #expect(fixture.service.activity.isEmpty)
        }
    }

    @Test func aMeetingKeptFromTheAIGetsNoNotes() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Private")
            try fixture.store.setAIExcluded(true, for: id)
            #expect(await fixture.follow())
            try fixture.transcribe(id)
            await settle()
            #expect(try fixture.store.notes(for: id) == nil)
            #expect(fixture.provider.calls.isEmpty)
            fixture.service.write(sessionID: id)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
        }
    }

    @Test func meetingsTranscribedBeforeTheLibraryWasFollowedAreNotWrittenFor() async throws {
        try await withFixture { fixture in
            let old = try fixture.session("Old")
            try fixture.transcribe(old)
            #expect(await fixture.follow())
            await settle()
            #expect(try fixture.store.notes(for: old) == nil)
            #expect(fixture.provider.calls.isEmpty)
        }
    }

    @Test func aTranscriptMadeAgainKeepsTheNotesThatExist() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            let existing = SessionNotes(
                sessionID: id, content: NotesContent(summary: "Mine", decisions: [], actionItems: [], openQuestions: []), model: "m",
                endpointHost: "localhost", isLocal: true, createdAt: .now)
            try fixture.store.saveNotes(existing)
            #expect(await fixture.follow())
            try fixture.store.requestTranscription(for: id)
            try fixture.store.setTranscriptStatus(.pending, for: id)
            try fixture.transcribe(id)
            await settle()
            #expect(try fixture.store.notes(for: id)?.content.summary == "Mine")
            #expect(fixture.provider.calls.isEmpty)
        }
    }

    @Test func meetingsAreWrittenForOneAtATimeInTheOrderTheyFinished() async throws {
        try await withFixture(provider: ScriptedProvider(notesJSON, delay: .milliseconds(120))) { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 100)
            let third = try fixture.session("Third", at: 200)
            #expect(await fixture.follow())
            try fixture.transcribe(first)
            try fixture.transcribe(second)
            try fixture.transcribe(third)
            #expect(await eventually { [first, second, third].allSatisfy { (try? fixture.store.notes(for: $0)) != nil } })
            #expect(fixture.provider.mostInFlight == 1)
            #expect(fixture.provider.calls.count == 3)
            #expect(await eventually { fixture.service.activity.isEmpty })
        }
    }

    @Test func aFailedWriteKeepsTheOldNotesAndSaysWhy() async throws {
        let failing = ScriptedProvider { _ in throw AIError.rateLimited }
        try await withFixture(provider: failing) { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            let existing = SessionNotes(
                sessionID: id, content: NotesContent(summary: "Old notes", decisions: [], actionItems: [], openQuestions: []), model: "m",
                endpointHost: "localhost", isLocal: true, createdAt: .now)
            try fixture.store.saveNotes(existing)
            #expect(await fixture.follow())
            fixture.service.write(sessionID: id)
            #expect(await eventually { fixture.service.activity[id] == .failed(.rateLimited) })
            #expect(try fixture.store.notes(for: id)?.content.summary == "Old notes")
            // Writing again replaces the failure with the work.
            fixture.service.write(sessionID: id)
            #expect(fixture.service.activity[id] == .writing)
        }
    }

    @Test func writingAgainReplacesTheNotes() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.service.write(sessionID: id)
            #expect(fixture.service.activity[id] == .writing)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(try fixture.store.notes(for: id)?.content.summary == "The team agreed.")
            #expect(await eventually { fixture.service.activity.isEmpty })
        }
    }

    @Test func keepingAMeetingFromTheAIDropsTheWriteInProgress() async throws {
        try await withFixture(provider: ScriptedProvider(notesJSON, delay: .milliseconds(200))) { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.service.write(sessionID: id)
            #expect(await eventually { fixture.provider.calls.count == 1 })
            try fixture.store.setAIExcluded(true, for: id)
            fixture.service.cancel(sessionID: id)
            #expect(fixture.service.activity[id] == nil)
            try? await Task.sleep(for: .milliseconds(500))
            #expect(try fixture.store.notes(for: id) == nil)
            #expect(fixture.service.activity.isEmpty)
        }
    }

    @Test func cancellingAWaitingWriteMeansItIsNeverStarted() async throws {
        try await withFixture(provider: ScriptedProvider(notesJSON, delay: .milliseconds(200))) { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 100)
            try fixture.transcribe(first)
            try fixture.transcribe(second)
            #expect(await fixture.follow())
            fixture.service.write(sessionID: first)
            fixture.service.write(sessionID: second)
            #expect(fixture.service.activity[second] == .writing)
            fixture.service.cancel(sessionID: second)
            #expect(fixture.service.activity[second] == nil)
            #expect(await eventually { (try? fixture.store.notes(for: first)) != nil })
            await settle()
            #expect(try fixture.store.notes(for: second) == nil)
            #expect(fixture.provider.calls.count == 1)
        }
    }

    @Test func nothingIsWrittenWithoutAConnectedAIWhenAskedFor() async throws {
        try await withFixture { fixture in
            fixture.isConnected = false
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.service.write(sessionID: id)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
            #expect(fixture.service.activity.isEmpty)
        }
    }

    @Test func cancellingEverythingDropsTheWriteInProgressAndTheOnesThatWait() async throws {
        try await withFixture(provider: ScriptedProvider(notesJSON, delay: .milliseconds(200))) { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 100)
            let third = try fixture.session("Third", at: 200)
            for id in [first, second, third] { try fixture.transcribe(id) }
            #expect(await fixture.follow())
            for id in [first, second, third] { fixture.service.write(sessionID: id) }
            #expect(await eventually { fixture.provider.calls.count == 1 })
            #expect(fixture.service.activity.count == 3)
            fixture.isConnected = false
            fixture.service.cancelAll()
            #expect(fixture.service.activity.isEmpty)
            try? await Task.sleep(for: .milliseconds(600))
            for id in [first, second, third] { #expect(try fixture.store.notes(for: id) == nil) }
            #expect(fixture.provider.calls.count == 1)
            #expect(fixture.service.activity.isEmpty)
        }
    }

    @Test func notesCanBeWrittenAgainAfterEverythingWasCancelled() async throws {
        try await withFixture(provider: ScriptedProvider(notesJSON, delay: .milliseconds(100))) { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.service.write(sessionID: id)
            #expect(await eventually { fixture.provider.calls.count == 1 })
            fixture.service.cancelAll()
            try? await Task.sleep(for: .milliseconds(400))
            fixture.service.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(await eventually { fixture.service.activity.isEmpty })
        }
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        await Self.eventually(condition)
    }
}
