// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import LeanMemoAI
@testable import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
@Suite(.serialized) struct DescriptionServiceTests {
    private typealias Fixture = AIServicesFixture

    private func withFixture(provider: ScriptedProvider = ScriptedProvider(), _ body: (Fixture) async throws -> Void) async throws {
        let fixture = try Fixture(provider: provider)
        defer { fixture.cleanUp() }
        fixture.descriptions.setStore(fixture.store)
        try await body(fixture)
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(300))
    }

    // MARK: By itself

    @Test func aScreenshotIsDescribedWhenItsTextHasBeenRead() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Weekly planning")
            let shot = try fixture.screenshot(in: id, seconds: 65)
            fixture.descriptions.screenshotRecognised(id: shot)
            #expect(fixture.descriptions.activity[shot] == .describing)
            #expect(await eventually { (try? fixture.store.screenshot(id: shot))?.description != nil })
            let stored = try #require(try fixture.store.screenshot(id: shot))
            #expect(stored.description?.kind == .slide)
            #expect(stored.descriptionText?.contains("A slide with four launch items.") == true)
            #expect(stored.descriptionSource == AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false))
            #expect(await eventually { fixture.descriptions.activity.isEmpty })
            let request = try #require(fixture.provider.requests.first)
            #expect(fixture.provider.requests.count == 1)
            #expect(request.schema == "screenshot_description")
            #expect(request.images.count == 1)
            #expect(request.user.contains("Meeting: Weekly planning"))
            #expect(request.user.contains("Time in the recording: 1:05"))
            #expect(request.user.contains("Launch checklist"))
        }
    }

    @Test func theDescriptionMakesTheScreenshotSearchable() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("A")
            let shot = try fixture.screenshot(in: id, text: "nothing relevant")
            fixture.descriptions.screenshotRecognised(id: shot)
            #expect(await eventually { (try? fixture.store.screenshot(id: shot))?.description != nil })
            let matches = try await fixture.store.searchScreenshots(SearchQuery("northwind"))
            #expect(matches[id]?.firstScreenshotID == shot)
        }
    }

    @Test func nothingIsDescribedWhileNoAIIsConnected() async throws {
        try await withFixture { fixture in
            fixture.isConnected = false
            let shot = try fixture.screenshot(in: try fixture.session("A"))
            fixture.descriptions.screenshotRecognised(id: shot)
            fixture.descriptions.describe(screenshotID: shot)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
            #expect(fixture.descriptions.activity.isEmpty)
            #expect(try fixture.store.screenshot(id: shot)?.description == nil)
        }
    }

    @Test func nothingOfAMeetingKeptFromTheAIIsSent() async throws {
        try await withFixture { fixture in
            let id = try fixture.session("Private")
            try fixture.store.setAIExcluded(true, for: id)
            let shot = try fixture.screenshot(in: id)
            fixture.descriptions.screenshotRecognised(id: shot)
            fixture.descriptions.describe(screenshotID: shot)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
            #expect(fixture.descriptions.activity.isEmpty)
            #expect(try fixture.store.screenshot(id: shot)?.description == nil)
        }
    }

    @Test func nothingIsDescribedByItselfWhenAutomaticIsOff() async throws {
        try await withFixture { fixture in
            fixture.settings.aiNotesAutomatic = false
            let shot = try fixture.screenshot(in: try fixture.session("A"))
            fixture.descriptions.screenshotRecognised(id: shot)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
            // The person can still ask.
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { (try? fixture.store.screenshot(id: shot))?.description != nil })
        }
    }

    @Test func aScreenshotWithNoRecordingIsNeverDescribed() async throws {
        try await withFixture { fixture in
            let loose = try fixture.screenshot(in: nil)
            fixture.descriptions.screenshotRecognised(id: loose)
            fixture.descriptions.describe(screenshotID: loose)
            await settle()
            #expect(fixture.provider.calls.isEmpty)
            #expect(fixture.descriptions.activity.isEmpty)
        }
    }

    @Test func aScreenshotThatIsDescribedAlreadyIsNotDescribedAgainByItself() async throws {
        try await withFixture { fixture in
            let shot = try fixture.screenshot(in: try fixture.session("A"))
            fixture.descriptions.screenshotRecognised(id: shot)
            #expect(await eventually { (try? fixture.store.screenshot(id: shot))?.description != nil })
            #expect(await eventually { fixture.descriptions.activity.isEmpty })
            fixture.descriptions.screenshotRecognised(id: shot)
            await settle()
            #expect(fixture.provider.calls.count == 1)
        }
    }

    // MARK: By hand

    @Test func describingByHandReplacesTheDescription() async throws {
        let answers = ScriptedProvider { _ in descriptionJSON.replacingOccurrences(of: "A slide with four launch items.", with: "A new text.") }
        try await withFixture(provider: answers) { fixture in
            let shot = try fixture.screenshot(in: try fixture.session("A"))
            try fixture.store.saveDescription(
                ScreenshotDescription(kind: .chat, app: nil, title: "Old", description: "Old text.", people: [], companies: [], keywords: []),
                source: AISource(model: "m", host: "localhost", isLocal: true), at: .now, for: shot)
            fixture.descriptions.describe(screenshotID: shot)
            #expect(fixture.descriptions.activity[shot] == .describing)
            #expect(await eventually { (try? fixture.store.screenshot(id: shot))?.description?.description == "A new text." })
            #expect(try fixture.store.screenshot(id: shot)?.descriptionIsLocal == false)
            #expect(await eventually { fixture.descriptions.activity.isEmpty })
        }
    }

    @Test func aScreenshotWithNoTextCanBeDescribedFromItsPictureAlone() async throws {
        try await withFixture { fixture in
            let shot = try fixture.screenshot(in: try fixture.session("A"), text: nil)
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { (try? fixture.store.screenshot(id: shot))?.description != nil })
            #expect(fixture.provider.requests.first?.user.contains("Text recognised") == false)
        }
    }

    // MARK: Failure

    @Test func aFailureIsKeptSoTheLibraryCanSayWhy() async throws {
        try await withFixture(provider: ScriptedProvider(failingDescriptionsWith: .rateLimited)) { fixture in
            let shot = try fixture.screenshot(in: try fixture.session("A"))
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { fixture.descriptions.activity[shot] == .failed(.rateLimited) })
            #expect(try fixture.store.screenshot(id: shot)?.description == nil)
            // Trying again replaces the failure with the work.
            fixture.descriptions.describe(screenshotID: shot)
            #expect(fixture.descriptions.activity[shot] == .describing)
        }
    }

    @Test func aFailedAttemptKeepsTheOldDescription() async throws {
        try await withFixture(provider: ScriptedProvider(failingDescriptionsWith: .offline)) { fixture in
            let shot = try fixture.screenshot(in: try fixture.session("A"))
            try fixture.store.saveDescription(
                ScreenshotDescription(kind: .chat, app: nil, title: "Old", description: "Old text.", people: [], companies: [], keywords: []),
                source: AISource(model: "m", host: "localhost", isLocal: true), at: .now, for: shot)
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { fixture.descriptions.activity[shot] == .failed(.offline) })
            #expect(try fixture.store.screenshot(id: shot)?.description?.title == "Old")
        }
    }

    @Test func aFileThatCannotBeReadSendsNothing() async throws {
        try await withFixture { fixture in
            let shot = try fixture.screenshot(in: try fixture.session("A"), hasFile: false)
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { fixture.descriptions.activity.isEmpty })
            #expect(fixture.provider.calls.isEmpty)
            #expect(try fixture.store.screenshot(id: shot)?.description == nil)
        }
    }

    // MARK: One at a time, and cancelling

    @Test func screenshotsAreDescribedOneAtATimeInTheOrderTheyWereAskedFor() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(100))) { fixture in
            let id = try fixture.session("A")
            let shots = try (1...3).map { try fixture.screenshot(in: id, seconds: $0) }
            for shot in shots { fixture.descriptions.describe(screenshotID: shot) }
            #expect(shots.allSatisfy { fixture.descriptions.activity[$0] == .describing })
            #expect(await eventually { shots.allSatisfy { (try? fixture.store.screenshot(id: $0))?.description != nil } })
            #expect(fixture.provider.mostInFlight == 1)
            #expect(fixture.provider.calls.count == 3)
        }
    }

    @Test func aDescriptionAndNotesShareOneLine() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(100))) { fixture in
            let meeting = try fixture.session("Meeting", at: 0)
            try fixture.transcribe(meeting)
            let other = try fixture.session("Other", at: 100)
            let shot = try fixture.screenshot(in: other)
            fixture.notesService.setStore(fixture.store)
            fixture.notesService.write(sessionID: meeting)
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { (try? fixture.store.notes(for: meeting)) != nil && (try? fixture.store.screenshot(id: shot))?.description != nil })
            #expect(fixture.provider.mostInFlight == 1)
            #expect(fixture.provider.calls == ["meeting_notes", "screenshot_description"])
        }
    }

    @Test func cancellingASessionDropsItsDescriptionsThatWait() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(200))) { fixture in
            let kept = try fixture.session("Kept", at: 0)
            let dropped = try fixture.session("Dropped", at: 100)
            let first = try fixture.screenshot(in: kept)
            let second = try fixture.screenshot(in: dropped)
            fixture.descriptions.describe(screenshotID: first)
            fixture.descriptions.describe(screenshotID: second)
            fixture.descriptions.cancel(sessionID: dropped)
            #expect(fixture.descriptions.activity[second] == nil)
            #expect(await eventually { (try? fixture.store.screenshot(id: first))?.description != nil })
            await settle()
            #expect(try fixture.store.screenshot(id: second)?.description == nil)
            #expect(fixture.provider.calls.count == 1)
        }
    }

    @Test func cancellingTheSessionWhoseDescriptionRunsSavesNothing() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(200))) { fixture in
            let id = try fixture.session("A")
            let shot = try fixture.screenshot(in: id)
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { fixture.provider.calls.count == 1 })
            fixture.descriptions.cancel(sessionID: id)
            #expect(fixture.descriptions.activity.isEmpty)
            try? await Task.sleep(for: .milliseconds(500))
            #expect(try fixture.store.screenshot(id: shot)?.description == nil)
            #expect(fixture.descriptions.activity.isEmpty)
        }
    }

    @Test func keepingAMeetingFromTheAIWhileADescriptionRunsDropsTheAnswer() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(200))) { fixture in
            let id = try fixture.session("A")
            let shot = try fixture.screenshot(in: id)
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { fixture.provider.calls.count == 1 })
            try fixture.store.setAIExcluded(true, for: id)
            try? await Task.sleep(for: .milliseconds(500))
            #expect(try fixture.store.screenshot(id: shot)?.description == nil)
        }
    }

    @Test func disconnectingDropsEverythingThatRunsOrWaits() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(200))) { fixture in
            let id = try fixture.session("A")
            let shots = try (1...3).map { try fixture.screenshot(in: id, seconds: $0) }
            for shot in shots { fixture.descriptions.describe(screenshotID: shot) }
            #expect(await eventually { fixture.provider.calls.count == 1 })
            fixture.isConnected = false
            fixture.descriptions.cancelAll()
            #expect(fixture.descriptions.activity.isEmpty)
            try? await Task.sleep(for: .milliseconds(600))
            for shot in shots { #expect(try fixture.store.screenshot(id: shot)?.description == nil) }
            #expect(fixture.provider.calls.count == 1)
        }
    }

    @Test func descriptionsCanBeAskedForAgainAfterEverythingWasCancelled() async throws {
        try await withFixture(provider: ScriptedProvider(delay: .milliseconds(100))) { fixture in
            let shot = try fixture.screenshot(in: try fixture.session("A"))
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { fixture.provider.calls.count == 1 })
            fixture.descriptions.cancelAll()
            try? await Task.sleep(for: .milliseconds(400))
            fixture.descriptions.describe(screenshotID: shot)
            #expect(await eventually { (try? fixture.store.screenshot(id: shot))?.description != nil })
        }
    }
}
