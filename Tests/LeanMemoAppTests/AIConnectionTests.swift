// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import LeanMemoAI
@testable import LeanMemoCore
import LeanMemoUI
import Synchronization
import Testing
@testable import LeanMemo

@MainActor
@Suite(.serialized) struct AIConnectionTests {
    @MainActor private struct Fixture {
        let settings: AppSettings
        let keys: MemoryKeyStore
        let http: StubHTTP
        let connection: AIConnection

        init(http: StubHTTP = StubHTTP(models: ["gpt-6-luna", "gpt-6-terra"]), keys: MemoryKeyStore = MemoryKeyStore(), defaults: UserDefaults) {
            settings = AppSettings(defaults: defaults)
            self.keys = keys
            self.http = http
            connection = AIConnection(settings: settings, keys: keys, http: http)
        }
    }

    private func withFixture(
        http: StubHTTP = StubHTTP(models: ["gpt-6-luna", "gpt-6-terra"]), keys: MemoryKeyStore = MemoryKeyStore(), setUp: (AppSettings) -> Void = { _ in },
        _ body: (Fixture) async throws -> Void
    ) async throws {
        let suite = "LeanMemoAITests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        setUp(AppSettings(defaults: defaults))
        try await body(Fixture(http: http, keys: keys, defaults: defaults))
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func settled(_ connection: AIConnection) async -> Bool {
        await eventually { connection.status != .connecting }
    }

    @Test func nothingIsConnectedAtFirst() async throws {
        try await withFixture { fixture in
            #expect(!fixture.connection.isConnected)
            #expect(fixture.connection.status == .notConnected)
            #expect(fixture.connection.endpoint == nil)
            #expect(fixture.connection.connectedAI == nil)
        }
    }

    @Test func aServerOnTheInternetNeedsConsentBeforeAnythingIsSent() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            #expect(fixture.connection.consentHost == "api.openai.com")
            #expect(fixture.http.requests.isEmpty)
            #expect(!fixture.connection.isConnected)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func consentConnectsSavesTheSettingsAndKeepsTheKeyInTheKeychain() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "https://api.openai.com/v1/", apiKey: " sk-test ", model: "gpt-6-luna")
            fixture.connection.confirmConsent()
            #expect(fixture.connection.consentHost == nil)
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .connected(host: "api.openai.com"))
            #expect(fixture.connection.isConnected)
            #expect(fixture.connection.hasSavedKey)
            #expect(fixture.connection.models == ["gpt-6-luna", "gpt-6-terra"])
            #expect(fixture.settings.aiConnected)
            #expect(fixture.settings.aiAddress == "https://api.openai.com/v1/")
            #expect(fixture.settings.aiModel == "gpt-6-luna")
            #expect(fixture.keys.stored == "sk-test")
            #expect(fixture.http.requests.map { $0.url?.absoluteString } == ["https://api.openai.com/v1/models"])
            #expect(fixture.http.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
            #expect(fixture.connection.endpoint?.host == "api.openai.com")
            #expect(fixture.connection.connectedAI?.source == AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false))
        }
    }

    @Test func decliningConsentSendsAndSavesNothing() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            fixture.connection.cancelConsent()
            #expect(fixture.connection.consentHost == nil)
            #expect(fixture.connection.status == .notConnected)
            fixture.connection.confirmConsent()
            #expect(fixture.http.requests.isEmpty)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func aServerOnThisMacConnectsWithoutConsentAndWithoutAKey() async throws {
        try await withFixture(http: StubHTTP(models: ["llama-4-8b"])) { fixture in
            fixture.connection.connect(address: "http://localhost:11434/v1", apiKey: "", model: "llama-4-8b")
            #expect(fixture.connection.consentHost == nil)
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .connected(host: "localhost"))
            #expect(!fixture.connection.hasSavedKey)
            #expect(fixture.http.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(fixture.connection.connectedAI?.source.isLocal == true)
        }
    }

    @Test func aModelThatTheServerDoesNotListFailsAndChangesNothing() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "http://localhost:11434/v1", apiKey: "k", model: "gpt-6-sol")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .failed(.modelNotListed("gpt-6-sol")))
            #expect(!fixture.connection.isConnected)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.settings.aiModel == AppSettings.defaultAIModel)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func aServerThatListsNoModelsIsTakenAtItsWord() async throws {
        try await withFixture(http: StubHTTP(models: [])) { fixture in
            fixture.connection.connect(address: "http://localhost:1234/v1", apiKey: "", model: "anything")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.isConnected)
        }
    }

    @Test func aRefusedKeyIsReportedAndNothingIsSaved() async throws {
        try await withFixture(http: StubHTTP { _ in (401, #"{"error":{"message":"bad key"}}"#) }) { fixture in
            fixture.connection.connect(address: "http://localhost:1234/v1", apiKey: "wrong", model: "m")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .failed(.unauthorized))
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func anAddressThatIsNotAllowedFailsWithoutAnyRequest() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "http://example.com/v1", apiKey: "k", model: "m")
            #expect(fixture.connection.status == .failed(.invalidAddress))
            #expect(fixture.connection.consentHost == nil)
            #expect(fixture.http.requests.isEmpty)
        }
    }

    @Test func aKeyThatCannotBeStoredFailsTheConnection() async throws {
        try await withFixture(keys: MemoryKeyStore(failsToSave: true)) { fixture in
            fixture.connection.connect(address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .failed(.keyNotSaved))
            #expect(!fixture.connection.isConnected)
            #expect(!fixture.settings.aiConnected)
        }
    }

    @Test func disconnectingRemovesTheKeyAndStopsEverything() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            #expect(fixture.keys.stored == "k")
            fixture.connection.disconnect()
            #expect(!fixture.connection.isConnected)
            #expect(fixture.connection.status == .notConnected)
            #expect(!fixture.connection.hasSavedKey)
            #expect(fixture.connection.models.isEmpty)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == nil)
            #expect(fixture.connection.connectedAI == nil)
            #expect(fixture.connection.endpoint == nil)
        }
    }

    @Test func changingTheModelOfTheServerThatIsConnectedNeedsNoNewConsent() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection))
            fixture.connection.connect(address: "https://api.openai.com/v1", apiKey: "", model: "gpt-6-terra")
            #expect(fixture.connection.consentHost == nil)
            #expect(await settled(fixture.connection))
            #expect(fixture.settings.aiModel == "gpt-6-terra")
            // An empty key field keeps the saved key for the same server.
            #expect(fixture.keys.stored == "sk-test")
            #expect(fixture.http.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        }
    }

    @Test func movingToAnotherInternetServerAsksAgainAndDoesNotTakeTheSavedKeyAlong() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection))
            fixture.connection.connect(address: "https://api.example.org/v1", apiKey: "", model: "gpt-6-luna")
            #expect(fixture.connection.consentHost == "api.example.org")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection))
            #expect(fixture.http.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(fixture.connection.status == .connected(host: "api.example.org"))
            #expect(!fixture.connection.hasSavedKey)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func aFailedChangeLeavesTheConnectionThatWorks() async throws {
        let failing = StubHTTP { request in
            request.url?.host == "localhost" ? (200, #"{"data":[{"id":"gpt-6-luna"}]}"#) : (500, "{}")
        }
        try await withFixture(http: failing) { fixture in
            fixture.connection.connect(address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            fixture.connection.connect(address: "http://127.0.0.1:1234/v1", apiKey: "k2", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            if case .failed = fixture.connection.status {} else { Issue.record("expected a failure") }
            #expect(fixture.connection.isConnected)
            #expect(fixture.settings.aiAddress == "http://localhost:1234/v1")
            #expect(fixture.keys.stored == "k")
        }
    }

    @Test func aSavedConnectionIsRestoredAtLaunch() async throws {
        try await withFixture(keys: MemoryKeyStore(key: "sk-saved"), setUp: {
            $0.aiAddress = "https://api.openai.com/v1"
            $0.aiModel = "gpt-6-luna"
            $0.aiConnected = true
        }) { fixture in
            #expect(fixture.connection.isConnected)
            #expect(fixture.connection.status == .connected(host: "api.openai.com"))
            #expect(fixture.connection.hasSavedKey)
            #expect(fixture.http.requests.isEmpty)
        }
    }

    @Test func aConnectionWithAnUnusableSavedAddressIsNotRestored() async throws {
        try await withFixture(setUp: {
            $0.aiAddress = "ftp://nowhere"
            $0.aiConnected = true
        }) { fixture in
            #expect(!fixture.connection.isConnected)
        }
    }

    // MARK: Asking for the models again

    private func restored(address: String = "https://api.openai.com/v1", model: String = "gpt-6-luna") -> (AppSettings) -> Void {
        {
            $0.aiAddress = address
            $0.aiModel = model
            $0.aiConnected = true
        }
    }

    @Test func aRestoredConnectionAsksItsServerForTheModelsWithTheSavedKey() async throws {
        try await withFixture(keys: MemoryKeyStore(key: "sk-saved"), setUp: restored()) { fixture in
            #expect(fixture.connection.models.isEmpty)
            fixture.connection.refreshModels()
            #expect(await eventually { fixture.connection.models == ["gpt-6-luna", "gpt-6-terra"] })
            #expect(fixture.http.requests.map { $0.url?.absoluteString } == ["https://api.openai.com/v1/models"])
            #expect(fixture.http.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-saved")
            #expect(fixture.connection.status == .connected(host: "api.openai.com"))
        }
    }

    @Test func theListIsReplacedByWhatTheServerListsNow() async throws {
        let listed = Mutex(["gpt-6-luna"])
        let http = StubHTTP { _ in
            let list = listed.withLock { $0 }.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
            return (200, #"{"data":[\#(list)]}"#)
        }
        try await withFixture(http: http) { fixture in
            fixture.connection.connect(address: "http://localhost:1234/v1", apiKey: "", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.models == ["gpt-6-luna"])
            listed.withLock { $0 = ["gpt-6-luna", "gpt-6-sol"] }
            fixture.connection.refreshModels()
            #expect(await eventually { fixture.connection.models == ["gpt-6-luna", "gpt-6-sol"] })
        }
    }

    @Test func nothingIsAskedWhileNothingIsConnected() async throws {
        try await withFixture { fixture in
            fixture.connection.refreshModels()
            try await Task.sleep(for: .milliseconds(150))
            #expect(fixture.http.requests.isEmpty)
            #expect(fixture.connection.models.isEmpty)
            #expect(fixture.connection.status == .notConnected)
        }
    }

    @Test func aFailureLeavesTheModelsAndTheStatusAsTheyAre() async throws {
        let failing = Mutex(false)
        let http = StubHTTP { _ in failing.withLock { $0 } ? (500, "{}") : (200, #"{"data":[{"id":"gpt-6-luna"}]}"#) }
        try await withFixture(http: http) { fixture in
            fixture.connection.connect(address: "http://localhost:1234/v1", apiKey: "", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            failing.withLock { $0 = true }
            fixture.connection.refreshModels()
            #expect(await eventually { fixture.http.requests.count == 2 })
            try await Task.sleep(for: .milliseconds(150))
            #expect(fixture.connection.models == ["gpt-6-luna"])
            #expect(fixture.connection.status == .connected(host: "localhost"))
            #expect(fixture.connection.isConnected)
            // The failure ended the request, so the next time the pane appears the list is asked for again.
            fixture.connection.refreshModels()
            #expect(await eventually { fixture.http.requests.count == 3 })
        }
    }

    @Test func noSecondRequestIsMadeWhileOneIsRunning() async throws {
        try await withFixture(http: StubHTTP(models: ["gpt-6-luna"], delay: .milliseconds(200)), setUp: restored(address: "http://localhost:1234/v1")) { fixture in
            fixture.connection.refreshModels()
            #expect(await eventually { fixture.http.requests.count == 1 })
            fixture.connection.refreshModels()
            #expect(await eventually { fixture.connection.models == ["gpt-6-luna"] })
            #expect(fixture.http.requests.count == 1)
        }
    }

    @Test func disconnectingDropsAListThatIsStillOnItsWay() async throws {
        try await withFixture(http: StubHTTP(models: ["gpt-6-luna"], delay: .milliseconds(200)), setUp: restored(address: "http://localhost:1234/v1")) { fixture in
            fixture.connection.refreshModels()
            #expect(await eventually { fixture.http.requests.count == 1 })
            fixture.connection.disconnect()
            try await Task.sleep(for: .milliseconds(400))
            #expect(fixture.connection.models.isEmpty)
            #expect(fixture.connection.status == .notConnected)
        }
    }
}
