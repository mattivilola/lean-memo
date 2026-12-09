// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization
@testable import LeanMemoAI
@testable import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
@Suite(.serialized) struct NotesServiceTests {
    private typealias Fixture = AIServicesFixture

    private func withFixture(provider: ScriptedProvider = ScriptedProvider(), _ body: (Fixture) async throws -> Void) async throws {
        let fixture = try Fixture(provider: provider)
        defer { fixture.cleanUp() }
        try await body(fixture)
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
            #expect(await eventually { fixture.notesService.activity.isEmpty })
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
            #expect(fixture.notesService.activity.isEmpty)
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
            fixture.notesService.write(sessionID: id)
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
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(120))) { fixture in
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
            #expect(await eventually { fixture.notesService.activity.isEmpty })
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
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { fixture.notesService.activity[id] == .failed(.rateLimited) })
            #expect(try fixture.store.notes(for: id)?.content.summary == "Old notes")
            // Writing again replaces the failure with the work.
            fixture.notesService.write(sessionID: id)
            #expect(fixture.notesService.activity[id] == .writing)
        }
    }

    @Test func writingAgainReplacesTheNotes() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(fixture.notesService.activity[id] == .writing)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(try fixture.store.notes(for: id)?.content.summary == "The team agreed.")
            #expect(await eventually { fixture.notesService.activity.isEmpty })
        }
    }

    @Test func keepingAMeetingFromTheAIDropsTheWriteInProgress() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(200))) { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { fixture.provider.calls.count == 1 })
            try fixture.store.setAIExcluded(true, for: id)
            fixture.notesService.cancel(sessionID: id)
            #expect(fixture.notesService.activity[id] == nil)
            try? await Task.sleep(for: .milliseconds(500))
            #expect(try fixture.store.notes(for: id) == nil)
            #expect(fixture.notesService.activity.isEmpty)
        }
    }

    @Test func cancellingAWaitingWriteMeansItIsNeverStarted() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(200))) { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 100)
            try fixture.transcribe(first)
            try fixture.transcribe(second)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: first)
            fixture.notesService.write(sessionID: second)
            #expect(fixture.notesService.activity[second] == .writing)
            fixture.notesService.cancel(sessionID: second)
            #expect(fixture.notesService.activity[second] == nil)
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
            fixture.notesService.write(sessionID: id)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
            #expect(fixture.notesService.activity.isEmpty)
        }
    }

    @Test func cancellingEverythingDropsTheWriteInProgressAndTheOnesThatWait() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(200))) { fixture in
            let first = try fixture.session("First", at: 0)
            let second = try fixture.session("Second", at: 100)
            let third = try fixture.session("Third", at: 200)
            for id in [first, second, third] { try fixture.transcribe(id) }
            #expect(await fixture.follow())
            for id in [first, second, third] { fixture.notesService.write(sessionID: id) }
            #expect(await eventually { fixture.provider.calls.count == 1 })
            #expect(fixture.notesService.activity.count == 3)
            fixture.isConnected = false
            fixture.notesService.cancelAll()
            #expect(fixture.notesService.activity.isEmpty)
            try? await Task.sleep(for: .milliseconds(600))
            for id in [first, second, third] { #expect(try fixture.store.notes(for: id) == nil) }
            #expect(fixture.provider.calls.count == 1)
            #expect(fixture.notesService.activity.isEmpty)
        }
    }

    @Test func notesCanBeWrittenAgainAfterEverythingWasCancelled() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(100))) { fixture in
            let id = try fixture.session("A")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { fixture.provider.calls.count == 1 })
            fixture.notesService.cancelAll()
            try? await Task.sleep(for: .milliseconds(400))
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(await eventually { fixture.notesService.activity.isEmpty })
        }
    }


    // MARK: Screenshots in the notes job

    @Test func theNotesJobDescribesTheMissingScreenshotsBeforeTheNotesAreWritten() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Weekly planning")
            let first = try fixture.screenshot(in: id, seconds: 5)
            let second = try fixture.screenshot(in: id, seconds: 30)
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(fixture.provider.calls == ["screenshot_description", "screenshot_description", "meeting_notes"])
            let requests = fixture.provider.requests
            #expect(requests.prefix(2).allSatisfy { $0.images.count == 1 && !$0.images[0].isEmpty })
            #expect(requests[2].images.isEmpty)
            #expect(requests[2].user.contains("[S1] 0:05 slide, Launch checklist: A slide with four launch items."))
            #expect(requests[2].user.contains("[S2] 0:30 slide, Launch checklist:"))
            for screenshot in [first, second] {
                let stored = try #require(try fixture.store.screenshot(id: screenshot))
                #expect(stored.description?.title == "Launch checklist")
                #expect(stored.descriptionSource == AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false))
            }
            #expect(await eventually { fixture.notesService.activity.isEmpty && fixture.descriptions.activity.isEmpty })
        }
    }

    @Test func aScreenshotThatIsDescribedAlreadyIsNotDescribedAgainByTheNotesJob() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("A")
            let described = try fixture.screenshot(in: id, seconds: 5)
            _ = try fixture.screenshot(in: id, seconds: 9)
            try fixture.store.saveDescription(
                ScreenshotDescription(kind: .chat, app: nil, title: "Old", description: "Kept.", people: [], companies: [], keywords: []),
                source: AISource(model: "m", host: "localhost", isLocal: true), at: .now, for: described)
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(fixture.provider.calls == ["screenshot_description", "meeting_notes"])
            #expect(try fixture.store.screenshot(id: described)?.description?.title == "Old")
        }
    }

    @Test func aScreenshotThatCannotBeDescribedDoesNotStopTheNotes() async throws {
        try await withFixture(provider: ScriptedProvider(failingDescriptionsWith: .rateLimited)) { fixture in
            let id = try fixture.session("A")
            let shot = try fixture.screenshot(in: id)
            let missingFile = try fixture.screenshot(in: id, seconds: 9, hasFile: false)
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(try fixture.store.screenshot(id: shot)?.description == nil)
            #expect(try fixture.store.screenshot(id: missingFile)?.description == nil)
            // Both ended in a state the Library shows, and the notes are not marked as failed.
            #expect(await eventually { fixture.notesService.activity.isEmpty })
            #expect(fixture.descriptions.activity[shot] == .failed(.rateLimited))
        }
    }

    @Test func screenshotsWithNoRecordingAreLeftAloneByTheNotesJob() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("A")
            let loose = try fixture.screenshot(in: nil)
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(fixture.provider.calls == ["meeting_notes"])
            #expect(try fixture.store.screenshot(id: loose)?.description == nil)
        }
    }

    @Test func notesWithoutAConnectedAIDescribeNothing() async throws {
        try await withFixture { fixture in
            fixture.isConnected = false
            let id = try fixture.session("A")
            try fixture.screenshot(in: id)
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
        }
    }

    // MARK: Title

    @Test func theTitleOfTheNotesReplacesTheAutomaticTitleOnce() async throws {
        let titled = ScriptedProvider {
            $0 == "meeting_notes" ? notesJSON.replacingOccurrences(of: #""title":null"#, with: #""title":"Launch checklist""#) : descriptionJSON
        }
        try await withFixture(provider: titled) { fixture in
            let id = try fixture.session("Zoom")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.session(id: id)?.title) == "Launch checklist" })
            try fixture.store.renameSession(id: id, title: "Mine")
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { fixture.notesService.activity.isEmpty })
            #expect(try fixture.store.session(id: id)?.title == "Mine")
        }
    }

    @Test func aTitleThePersonTypedIsNotReplacedByTheNotes() async throws {
        let titled = ScriptedProvider { _ in notesJSON.replacingOccurrences(of: #""title":null"#, with: #""title":"Launch checklist""#) }
        try await withFixture(provider: titled) { fixture in
            let id = try fixture.session("Zoom")
            try fixture.store.renameSession(id: id, title: "My own title")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.notes(for: id)) != nil })
            #expect(try fixture.store.session(id: id)?.title == "My own title")
        }
    }

    @Test func writingAgainDoesNotRenameTheMeetingASecondTime() async throws {
        let titles = Mutex(["First", "Second"])
        let provider = ScriptedProvider { _ in
            let title = titles.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
            return notesJSON.replacingOccurrences(of: #""title":null"#, with: #""title":"\#(title)""#)
        }
        try await withFixture(provider: provider) { fixture in
            let id = try fixture.session("Zoom")
            try fixture.transcribe(id)
            #expect(await fixture.follow())
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { (try? fixture.store.session(id: id)?.title) == "First" })
            #expect(await eventually { fixture.notesService.activity.isEmpty })
            fixture.notesService.write(sessionID: id)
            #expect(await eventually { fixture.provider.calls.count == 2 })
            #expect(await eventually { fixture.notesService.activity.isEmpty })
            #expect(try fixture.store.session(id: id)?.title == "First")
        }
    }
}
