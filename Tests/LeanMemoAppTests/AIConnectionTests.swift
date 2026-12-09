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
        let runner: StubCommandRunner
        let connection: AIConnection

        init(
            http: StubHTTP = StubHTTP(models: ["gpt-6-luna", "gpt-6-terra"]), keys: MemoryKeyStore = MemoryKeyStore(),
            runner: StubCommandRunner = .tools(), executables: Set<String>, defaults: UserDefaults
        ) {
            settings = AppSettings(defaults: defaults)
            self.keys = keys
            self.http = http
            self.runner = runner
            let tools = SubscriptionTools(runner: runner, locator: ToolLocator(fileSystem: FakeToolFileSystem(executables: executables)))
            connection = AIConnection(settings: settings, keys: keys, http: http, tools: tools)
        }
    }

    private static let codexPath = NSHomeDirectory() + "/.local/bin/codex"
    private static let agyPath = NSHomeDirectory() + "/.local/bin/agy"

    private func withFixture(
        http: StubHTTP = StubHTTP(models: ["gpt-6-luna", "gpt-6-terra"]), keys: MemoryKeyStore = MemoryKeyStore(),
        runner: StubCommandRunner = .tools(), executables: Set<String> = [codexPath, agyPath], setUp: (AppSettings) -> Void = { _ in },
        _ body: (Fixture) async throws -> Void
    ) async throws {
        let suite = "LeanMemoAITests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        setUp(AppSettings(defaults: defaults))
        try await body(Fixture(http: http, keys: keys, runner: runner, executables: executables, defaults: defaults))
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func settled(_ connection: AIConnection, _ kind: AIProviderKind = .server) async -> Bool {
        await eventually { connection.status(for: kind) != .connecting }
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
            fixture.connection.connect(.server, address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            #expect(fixture.connection.consent == .server(host: "api.openai.com"))
            #expect(fixture.http.requests.isEmpty)
            #expect(!fixture.connection.isConnected)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func consentConnectsSavesTheSettingsAndKeepsTheKeyInTheKeychain() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "https://api.openai.com/v1/", apiKey: " sk-test ", model: "gpt-6-luna")
            fixture.connection.confirmConsent()
            #expect(fixture.connection.consent == nil)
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
            fixture.connection.connect(.server, address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            fixture.connection.cancelConsent()
            #expect(fixture.connection.consent == nil)
            #expect(fixture.connection.status == .notConnected)
            fixture.connection.confirmConsent()
            #expect(fixture.http.requests.isEmpty)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func aServerOnThisMacConnectsWithoutConsentAndWithoutAKey() async throws {
        try await withFixture(http: StubHTTP(models: ["llama-4-8b"])) { fixture in
            fixture.connection.connect(.server, address: "http://localhost:11434/v1", apiKey: "", model: "llama-4-8b")
            #expect(fixture.connection.consent == nil)
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .connected(host: "localhost"))
            #expect(!fixture.connection.hasSavedKey)
            #expect(fixture.http.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(fixture.connection.connectedAI?.source.isLocal == true)
        }
    }

    @Test func aModelThatTheServerDoesNotListFailsAndChangesNothing() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "http://localhost:11434/v1", apiKey: "k", model: "gpt-6-sol")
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
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "", model: "anything")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.isConnected)
        }
    }

    @Test func aRefusedKeyIsReportedAndNothingIsSaved() async throws {
        try await withFixture(http: StubHTTP { _ in (401, #"{"error":{"message":"bad key"}}"#) }) { fixture in
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "wrong", model: "m")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .failed(.unauthorized))
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func anAddressThatIsNotAllowedFailsWithoutAnyRequest() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "http://example.com/v1", apiKey: "k", model: "m")
            #expect(fixture.connection.status == .failed(.invalidAddress))
            #expect(fixture.connection.consent == nil)
            #expect(fixture.http.requests.isEmpty)
        }
    }

    @Test func aKeyThatCannotBeStoredFailsTheConnection() async throws {
        try await withFixture(keys: MemoryKeyStore(failsToSave: true)) { fixture in
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.status == .failed(.keyNotSaved))
            #expect(!fixture.connection.isConnected)
            #expect(!fixture.settings.aiConnected)
        }
    }

    @Test func disconnectingRemovesTheKeyAndStopsEverything() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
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
            fixture.connection.connect(.server, address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection))
            fixture.connection.connect(.server, address: "https://api.openai.com/v1", apiKey: "", model: "gpt-6-terra")
            #expect(fixture.connection.consent == nil)
            #expect(await settled(fixture.connection))
            #expect(fixture.settings.aiModel == "gpt-6-terra")
            // An empty key field keeps the saved key for the same server.
            #expect(fixture.keys.stored == "sk-test")
            #expect(fixture.http.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        }
    }

    @Test func movingToAnotherInternetServerAsksAgainAndDoesNotTakeTheSavedKeyAlong() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "https://api.openai.com/v1", apiKey: "sk-test", model: "gpt-6-luna")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection))
            fixture.connection.connect(.server, address: "https://api.example.org/v1", apiKey: "", model: "gpt-6-luna")
            #expect(fixture.connection.consent == .server(host: "api.example.org"))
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
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            fixture.connection.connect(.server, address: "http://127.0.0.1:1234/v1", apiKey: "k2", model: "gpt-6-luna")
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
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "", model: "gpt-6-luna")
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
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "", model: "gpt-6-luna")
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

    // MARK: A subscription

    nonisolated private static let subscriptions: [AIProviderKind] = [.codex, .antigravity]

    @Test(arguments: subscriptions) func aSubscriptionNeedsConsentBeforeAnythingIsRun(kind: AIProviderKind) async throws {
        try await withFixture { fixture in
            fixture.connection.connect(kind, model: "")
            #expect(fixture.connection.consent == .subscription(kind))
            #expect(fixture.connection.status(for: kind) == .notConnected)
            #expect(fixture.runner.calls.isEmpty)
            #expect(!fixture.connection.isConnected)
            #expect(!fixture.settings.aiConnected)
        }
    }

    @Test(arguments: subscriptions) func decliningConsentRunsAndSavesNothing(kind: AIProviderKind) async throws {
        try await withFixture { fixture in
            fixture.connection.connect(kind, model: "m")
            fixture.connection.cancelConsent()
            #expect(fixture.connection.consent == nil)
            fixture.connection.confirmConsent()
            #expect(fixture.runner.calls.isEmpty)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.settings.aiProvider == .server)
            #expect(fixture.settings.subscriptionModel(for: kind) == "")
        }
    }

    @Test(arguments: subscriptions) func consentChecksTheToolAndConnectsWithoutMakingARequest(kind: AIProviderKind) async throws {
        try await withFixture { fixture in
            fixture.connection.connect(kind, model: " the-model ")
            fixture.connection.confirmConsent()
            #expect(fixture.connection.consent == nil)
            #expect(fixture.connection.status(for: kind) == .connecting)
            #expect(await settled(fixture.connection, kind))
            #expect(fixture.connection.status(for: kind) == .connected(host: kind.sourceHost))
            #expect(fixture.connection.connectedKind == kind)
            #expect(fixture.connection.isConnected)
            #expect(fixture.connection.subscription == kind)
            #expect(fixture.connection.endpoint == nil)
            #expect(fixture.settings.aiConnected)
            #expect(fixture.settings.aiProvider == kind)
            #expect(fixture.settings.subscriptionModel(for: kind) == "the-model")
            #expect(fixture.http.requests.isEmpty)
            // Only the version and the sign-in were asked: a request counts against the plan.
            let expected: [[String]] = [["--version"], kind == .codex ? ["login", "status"] : ["usage", "--json"]]
            #expect(fixture.runner.calls.map(\.arguments) == expected)
            #expect(fixture.keys.stored == nil)
        }
    }

    @Test func theAIOfASubscriptionNamesTheChosenModelOrTheTool() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.codex, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .codex))
            #expect(fixture.connection.connectedAI?.source == AISource(model: "Codex", host: "OpenAI (Codex)", isLocal: false))
            fixture.connection.connect(.codex, model: "gpt-6-terra")
            #expect(fixture.connection.consent == nil)
            #expect(await settled(fixture.connection, .codex))
            #expect(fixture.connection.connectedAI?.source == AISource(model: "gpt-6-terra", host: "OpenAI (Codex)", isLocal: false))
        }
        try await withFixture { fixture in
            fixture.connection.connect(.antigravity, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .antigravity))
            #expect(fixture.connection.connectedAI?.source == AISource(model: "Antigravity", host: "Google (Antigravity)", isLocal: false))
        }
    }

    @Test func theProviderOfASubscriptionStartsTheTool() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.antigravity, model: "m")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .antigravity))
            let ai = try #require(fixture.connection.connectedAI)
            let before = fixture.runner.calls.count
            _ = try? await ai.provider.complete(system: "S", user: "U", images: [], schema: ResponseSchema(name: "s", json: "{}"))
            let call = try #require(fixture.runner.calls.dropFirst(before).first)
            #expect(call.executable.path == Self.agyPath)
            #expect(call.arguments.contains("--print="))
        }
    }

    @Test(arguments: subscriptions) func aToolThatIsNotFoundFailsAndChangesNothing(kind: AIProviderKind) async throws {
        try await withFixture(executables: []) { fixture in
            fixture.connection.connect(kind, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, kind))
            #expect(fixture.connection.status(for: kind) == .failed(.toolNotFound(kind)))
            #expect(fixture.connection.tool(for: kind) == .notFound)
            #expect(!fixture.connection.isConnected)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.runner.calls.isEmpty)
        }
    }

    @Test func aToolThatIsNotSignedInFailsAndChangesNothing() async throws {
        try await withFixture(runner: .tools(codexSignedIn: false, antigravitySignedIn: false)) { fixture in
            for kind in Self.subscriptions {
                fixture.connection.connect(kind, model: "")
                fixture.connection.confirmConsent()
                #expect(await settled(fixture.connection, kind))
                #expect(fixture.connection.status(for: kind) == .failed(.notSignedIn(kind)))
                #expect(!fixture.connection.isConnected)
                #expect(!fixture.settings.aiConnected)
            }
        }
    }

    @Test func connectingAgainWithAnotherModelNeedsNoNewConsent() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.codex, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .codex))
            fixture.connection.connect(.codex, model: "gpt-6-terra")
            #expect(fixture.connection.consent == nil)
            #expect(await settled(fixture.connection, .codex))
            #expect(fixture.settings.subscriptionModel(for: .codex) == "gpt-6-terra")
        }
    }

    @Test func aFailedChangeLeavesTheSubscriptionThatWorks() async throws {
        let signedIn = Mutex(true)
        let runner = StubCommandRunner { call in
            call.arguments == ["login", "status"] && !signedIn.withLock { $0 }
                ? CommandResult(exitCode: 1, standardError: Data("Not logged in".utf8)) : CommandResult(exitCode: 0, standardOutput: Data("ok".utf8))
        }
        try await withFixture(runner: runner) { fixture in
            fixture.connection.connect(.codex, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .codex))
            signedIn.withLock { $0 = false }
            fixture.connection.connect(.codex, model: "other")
            #expect(await settled(fixture.connection, .codex))
            #expect(fixture.connection.status(for: .codex) == .failed(.notSignedIn(.codex)))
            #expect(fixture.connection.isConnected)
            #expect(fixture.settings.subscriptionModel(for: .codex) == "")
        }
    }

    @Test func switchingToAnotherSubscriptionNeedsConsentAndReplacesTheFirst() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.codex, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .codex))
            fixture.connection.connect(.antigravity, model: "")
            #expect(fixture.connection.consent == .subscription(.antigravity))
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .antigravity))
            #expect(fixture.connection.connectedKind == .antigravity)
            #expect(fixture.connection.status(for: .codex) == .notConnected)
            #expect(fixture.connection.status(for: .antigravity) == .connected(host: "Google (Antigravity)"))
            #expect(fixture.settings.aiProvider == .antigravity)
            #expect(fixture.connection.connectedAI?.source.host == "Google (Antigravity)")
        }
    }

    @Test func switchingFromTheServerToASubscriptionKeepsTheKeyAndStopsTheServer() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            fixture.connection.connect(.codex, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .codex))
            #expect(fixture.connection.connectedKind == .codex)
            #expect(fixture.connection.endpoint == nil)
            #expect(fixture.connection.models.isEmpty)
            #expect(fixture.connection.status(for: .server) == .notConnected)
            #expect(fixture.keys.stored == "k")
            #expect(fixture.connection.hasSavedKey)
            // The server's own settings stay for when it is connected again.
            #expect(fixture.settings.aiAddress == "http://localhost:1234/v1")
            #expect(fixture.settings.aiModel == "gpt-6-luna")
        }
    }

    @Test func theServerIsConnectedAgainWithTheKeyThatStayed() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "k", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            fixture.connection.connect(.codex, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .codex))
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            #expect(fixture.connection.connectedKind == .server)
            #expect(fixture.http.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer k")
            #expect(fixture.keys.stored == "k")
            #expect(fixture.settings.aiProvider == .server)
        }
    }

    @Test func aServerOnTheInternetAsksForConsentAgainAfterASubscriptionWasUsed() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "https://api.openai.com/v1", apiKey: "sk", model: "gpt-6-luna")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection))
            fixture.connection.connect(.antigravity, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .antigravity))
            fixture.connection.connect(.server, address: "https://api.openai.com/v1", apiKey: "", model: "gpt-6-luna")
            #expect(fixture.connection.consent == .server(host: "api.openai.com"))
        }
    }

    @Test(arguments: subscriptions) func disconnectingASubscriptionLeavesTheToolAndTheKeyAlone(kind: AIProviderKind) async throws {
        try await withFixture(keys: MemoryKeyStore(key: "sk-kept"), setUp: { $0.setToolPath("/chosen/\(kind.command)", for: kind) }) { fixture in
            fixture.connection.connect(kind, model: "m")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, kind))
            let commands = fixture.runner.calls
            fixture.connection.disconnect()
            #expect(!fixture.connection.isConnected)
            #expect(fixture.connection.status(for: kind) == .notConnected)
            #expect(fixture.connection.connectedAI == nil)
            #expect(fixture.connection.subscription == nil)
            #expect(!fixture.settings.aiConnected)
            #expect(fixture.keys.stored == "sk-kept")
            #expect(fixture.connection.hasSavedKey)
            // The tool is not started, signed out or moved, and the person's choice of it stays.
            #expect(fixture.runner.calls == commands)
            #expect(fixture.settings.toolPath(for: kind) == "/chosen/\(kind.command)")
            #expect(fixture.settings.subscriptionModel(for: kind) == "m")
        }
    }

    @Test(arguments: subscriptions) func aSavedSubscriptionIsRestoredAtLaunchWithoutStartingTheTool(kind: AIProviderKind) async throws {
        try await withFixture(setUp: {
            $0.aiProvider = kind
            $0.setSubscriptionModel("gpt-6-terra", for: kind)
            $0.aiConnected = true
        }) { fixture in
            #expect(fixture.connection.connectedKind == kind)
            #expect(fixture.connection.selected == kind)
            #expect(fixture.connection.status == .connected(host: kind.sourceHost))
            #expect(fixture.connection.connectedAI?.source == AISource(model: "gpt-6-terra", host: kind.sourceHost, isLocal: false))
            #expect(fixture.runner.calls.isEmpty)
            #expect(fixture.http.requests.isEmpty)
        }
    }

    @Test func aSavedServerThatIsNotTheLastKindIsNotRestoredAsASubscription() async throws {
        try await withFixture(setUp: {
            $0.aiAddress = "https://api.openai.com/v1"
            $0.aiConnected = true
        }) { fixture in
            #expect(fixture.connection.connectedKind == .server)
            #expect(fixture.connection.selected == .server)
        }
    }

    @Test func aKeyThatStayedWhileASubscriptionWasConnectedIsStillThereAtLaunch() async throws {
        try await withFixture(keys: MemoryKeyStore(key: "sk-kept"), setUp: {
            $0.aiProvider = .codex
            $0.aiConnected = true
        }) { fixture in
            #expect(fixture.connection.hasSavedKey)
            #expect(fixture.connection.endpoint == nil)
        }
    }

    @Test func aSubscriptionWhoseToolWasRemovedFailsItsRequestsAsNotFound() async throws {
        try await withFixture(executables: [], setUp: {
            $0.aiProvider = .codex
            $0.aiConnected = true
        }) { fixture in
            let ai = try #require(fixture.connection.connectedAI)
            await #expect(throws: AIError.toolNotFound(.codex)) {
                try await ai.provider.complete(system: "", user: "", images: [], schema: ResponseSchema(name: "s", json: "{}"))
            }
        }
    }

    // MARK: Its tool

    @Test func pickingAWayChangesNothingThatIsConnected() async throws {
        try await withFixture { fixture in
            fixture.connection.connect(.server, address: "http://localhost:1234/v1", apiKey: "", model: "gpt-6-luna")
            #expect(await settled(fixture.connection))
            fixture.connection.select(.codex)
            #expect(fixture.connection.selected == .codex)
            #expect(fixture.connection.connectedKind == .server)
            #expect(fixture.settings.aiConnected)
            #expect(fixture.connection.status == .notConnected)
            #expect(fixture.connection.endpoint != nil)
            #expect(fixture.settings.aiProvider == .server)
        }
    }

    @Test(arguments: subscriptions) func pickingASubscriptionLooksForItsToolAndAsksWhetherItIsSignedIn(kind: AIProviderKind) async throws {
        try await withFixture { fixture in
            fixture.connection.select(kind)
            #expect(fixture.connection.tool(for: kind) == .checking)
            #expect(await eventually { fixture.connection.tool(for: kind) != .checking })
            let path = kind == .codex ? "~/.local/bin/codex" : "~/.local/bin/agy"
            let signIn: ToolSignIn = kind == .codex ? .signedIn("Logged in using ChatGPT") : .signedIn(nil)
            #expect(fixture.connection.tool(for: kind) == .found(path: path, version: kind == .codex ? "codex-cli 0.174.0" : "1.5.26", signIn: signIn))
            #expect(fixture.http.requests.isEmpty)
        }
    }

    @Test func aToolThatIsNotThereIsShownAsNotFound() async throws {
        try await withFixture(executables: []) { fixture in
            fixture.connection.select(.antigravity)
            #expect(await eventually { fixture.connection.tool(for: .antigravity) == .notFound })
        }
    }

    @Test func aToolThatIsNotSignedInIsShownAsThat() async throws {
        try await withFixture(runner: .tools(codexSignedIn: false)) { fixture in
            fixture.connection.select(.codex)
            #expect(await eventually {
                if case .found(_, _, .notSignedIn) = fixture.connection.tool(for: .codex) { true } else { false }
            })
        }
    }

    @Test func theToolIsCheckedAgainWhenThePaneAppearsAndOnlyForTheWayThatIsShown() async throws {
        try await withFixture { fixture in
            fixture.connection.appeared()
            try await Task.sleep(for: .milliseconds(100))
            #expect(fixture.runner.calls.isEmpty)
            fixture.connection.select(.codex)
            #expect(await eventually { fixture.runner.calls.count == 2 })
            fixture.connection.appeared()
            #expect(await eventually { fixture.runner.calls.count == 4 })
            #expect(fixture.runner.calls.allSatisfy { $0.executable.lastPathComponent == "codex" })
        }
    }

    @Test func aToolThePersonChoseIsRememberedAndUsed() async throws {
        let chosen = "/Applications/Tools/codex"
        try await withFixture(executables: [chosen]) { fixture in
            fixture.connection.chooseTool(at: URL(filePath: chosen), for: .codex)
            #expect(fixture.settings.toolPath(for: .codex) == chosen)
            #expect(await eventually { fixture.connection.tool(for: .codex) != .checking })
            if case .found(let path, _, _) = fixture.connection.tool(for: .codex) { #expect(path == chosen) } else { Issue.record("expected the tool") }
            #expect(fixture.runner.calls.allSatisfy { $0.executable.path == chosen })
            fixture.connection.connect(.codex, model: "")
            fixture.connection.confirmConsent()
            #expect(await settled(fixture.connection, .codex))
            #expect(fixture.connection.isConnected)
        }
    }

    @Test func aChosenToolThatCannotBeRunFallsBackToTheUsualPlaces() async throws {
        try await withFixture(setUp: { $0.setToolPath("/gone/codex", for: .codex) }) { fixture in
            fixture.connection.select(.codex)
            #expect(await eventually { fixture.connection.tool(for: .codex) != .checking })
            if case .found(let path, _, _) = fixture.connection.tool(for: .codex) { #expect(path == "~/.local/bin/codex") } else { Issue.record("expected the tool") }
        }
    }
}
