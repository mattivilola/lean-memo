// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoAI

@Suite struct SubscriptionToolsTests {
    private let home = "/Users/anna"
    private var codex: URL { URL(filePath: "\(home)/.local/bin/codex") }
    private var agy: URL { URL(filePath: "/opt/homebrew/bin/agy") }

    private func tools(_ runner: StubCommandRunner, files: FakeFileSystem? = nil) -> SubscriptionTools {
        let files = files ?? FakeFileSystem(executables: [codex.path, agy.path])
        return SubscriptionTools(runner: runner, locator: ToolLocator(fileSystem: files, home: home))
    }

    @Test func aToolThatIsNotThereIsNotFoundAndNothingIsRun() async {
        let runner = StubCommandRunner(CommandResult())
        let report = await tools(runner, files: FakeFileSystem()).inspect(.codex, chosenPath: nil)
        #expect(report == nil)
        #expect(runner.calls.isEmpty)
    }

    @Test func codexIsAskedForItsVersionAndWhetherItIsSignedIn() async throws {
        let runner = StubCommandRunner { call in
            call.arguments == ["--version"] ? CommandResult(output: "codex-cli 0.174.0\n") : CommandResult(error: "Logged in using ChatGPT\n")
        }
        let report = try #require(await tools(runner).inspect(.codex, chosenPath: nil))
        #expect(report == ToolReport(executable: codex, version: "codex-cli 0.174.0", signIn: .signedIn("Logged in using ChatGPT")))
        #expect(runner.calls.map(\.arguments) == [["--version"], ["login", "status"]])
        #expect(runner.calls.allSatisfy { $0.executable == codex && $0.timeLimit == .seconds(30) && $0.input == nil })
        #expect(runner.calls.allSatisfy { $0.environment["PATH"]?.hasPrefix("\(home)/.local/bin:") == true })
    }

    @Test func codexsSignInLineMayComeOnStandardOutputToo() async throws {
        let runner = StubCommandRunner { call in
            call.arguments == ["--version"] ? CommandResult(output: "codex-cli 0.174.0") : CommandResult(output: "\nLogged in using an API key\n")
        }
        let report = try #require(await tools(runner).inspect(.codex, chosenPath: nil))
        #expect(report.signIn == .signedIn("Logged in using an API key"))
    }

    @Test func aCodexThatIsNotSignedInExitsWithAnError() async throws {
        let runner = StubCommandRunner { call in
            call.arguments == ["--version"] ? CommandResult(output: "codex-cli 0.174.0") : CommandResult(exitCode: 1, error: "Not logged in\n")
        }
        let report = try #require(await tools(runner).inspect(.codex, chosenPath: nil))
        #expect(report.signIn == .notSignedIn)
        #expect(report.version == "codex-cli 0.174.0")
    }

    @Test func antigravityIsSignedInWhenItsUsageReportsSuccess() async throws {
        let runner = StubCommandRunner { call in
            call.arguments == ["--version"] ? CommandResult(output: "1.5.26\n") : CommandResult(output: #"{"status":"SUCCESS","usage":{}}"#)
        }
        let report = try #require(await tools(runner).inspect(.antigravity, chosenPath: nil))
        #expect(report == ToolReport(executable: agy, version: "1.5.26", signIn: .signedIn(nil)))
        #expect(runner.calls.map(\.arguments) == [["--version"], ["usage", "--json"]])
    }

    @Test(arguments: [
        CommandResult(output: #"{"status":"ERROR"}"#), CommandResult(output: "not json"), CommandResult(output: ""),
        CommandResult(exitCode: 1, output: #"{"status":"SUCCESS"}"#),
    ]) func anythingElseFromAntigravityMeansNotSignedIn(usage: CommandResult) async throws {
        let runner = StubCommandRunner { call in call.arguments == ["--version"] ? CommandResult(output: "1.5.26") : usage }
        let report = try #require(await tools(runner).inspect(.antigravity, chosenPath: nil))
        #expect(report.signIn == .notSignedIn)
    }

    @Test func aToolThatCannotBeRunIsNotSignedInAndHasNoVersion() async throws {
        let runner = StubCommandRunner { _ in throw CommandError.launchFailed("broken") }
        let report = try #require(await tools(runner).inspect(.codex, chosenPath: nil))
        #expect(report == ToolReport(executable: codex, version: nil, signIn: .notSignedIn))
    }

    @Test func theChosenProgramIsTheOneThatIsAsked() async throws {
        let chosen = "/Applications/Tools/codex"
        let runner = StubCommandRunner(CommandResult(output: "1"))
        let files = FakeFileSystem(executables: [codex.path, chosen])
        let report = try #require(await tools(runner, files: files).inspect(.codex, chosenPath: chosen))
        #expect(report.executable.path == chosen)
        #expect(runner.calls.allSatisfy { $0.executable.path == chosen })
    }

    @Test func aProviderIsMadeForEachSubscriptionAndNotForTheServer() {
        let runner = StubCommandRunner(CommandResult())
        let tools = tools(runner)
        #expect(tools.provider(for: .codex, chosenPath: nil, model: "") is CodexProvider)
        #expect(tools.provider(for: .antigravity, chosenPath: nil, model: "") is AntigravityProvider)
        #expect(tools.provider(for: .server, chosenPath: nil, model: "") == nil)
    }

    @Test func aProviderThatCannotFindItsToolFailsEachRequestAsNotFound() async throws {
        let runner = StubCommandRunner(CommandResult())
        let provider = try #require(tools(runner, files: FakeFileSystem()).provider(for: .antigravity, chosenPath: nil, model: ""))
        let schema = ResponseSchema(name: "s", json: "{}")
        await #expect(throws: AIError.toolNotFound(.antigravity)) { try await provider.complete(system: "", user: "", images: [], schema: schema) }
        #expect(runner.calls.isEmpty)
    }

    @Test func aProviderRunsTheToolWhereItIsNow() async throws {
        let runner = StubCommandRunner(CommandResult(output: #"{"event":"result","result":{"status":"SUCCESS","structured_output":{}}}"#))
        let provider = try #require(tools(runner).provider(for: .antigravity, chosenPath: nil, model: "m"))
        _ = try await provider.complete(system: "S", user: "U", images: [], schema: ResponseSchema(name: "s", json: "{}"))
        #expect(runner.calls.first?.executable == agy)
        #expect(runner.calls.first?.arguments.suffix(2) == ["--model", "m"])
    }
}
