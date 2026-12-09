// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoAI

/// Runs `CodexProvider` against a stub runner. Nothing here starts the real `codex`.
@Suite struct CodexProviderTests {
    private let schema = ResponseSchema(name: "reply", json: #"{"type":"object","properties":{"a":{"type":"string"}},"required":["a"],"additionalProperties":false}"#)
    private let warnings = "WARNING: approvals are never asked\nWARNING: MCP server failed to start\n"

    /// A tool that writes `answer` where it was told to, as the real one does.
    private func writing(_ answer: String?, output: String = "", error: String? = nil) -> StubCommandRunner {
        StubCommandRunner { call in
            if let answer, let index = call.arguments.firstIndex(of: "-o") {
                try Data(answer.utf8).write(to: URL(filePath: call.arguments[index + 1]))
            }
            return CommandResult(output: output, error: error ?? warnings)
        }
    }

    private func provider(_ runner: StubCommandRunner, model: String = "") -> CodexProvider {
        CodexProvider(executable: fakeTool, model: model, runner: runner)
    }

    private func call(_ runner: StubCommandRunner) throws -> StubCommandRunner.Call {
        try #require(runner.calls.first)
    }

    @Test func theArgumentsAreExactlyThoseOfTheVerifiedCommandLine() async throws {
        let runner = writing(#"{"a":"b"}"#)
        _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
        let call = try call(runner)
        let folder = call.workingDirectory.path
        #expect(call.executable == fakeTool)
        #expect(call.arguments == [
            "exec", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only",
            "-c", "web_search=\"disabled\"", "--color", "never", "-C", folder,
            "--output-schema", "\(folder)/schema.json", "-o", "\(folder)/answer.json", "--json", "-",
        ])
    }

    @Test func aModelIsAskedForAfterTheFolder() async throws {
        let runner = writing(#"{"a":"b"}"#)
        _ = try await provider(runner, model: " gpt-6-terra ").complete(system: "S", user: "U", images: [], schema: schema)
        let call = try call(runner)
        let index = try #require(call.arguments.firstIndex(of: "-m"))
        #expect(call.arguments[index + 1] == "gpt-6-terra")
        #expect(call.arguments[index - 2] == "-C")
        #expect(call.arguments.count == 21)
    }

    @Test func anEmptyModelLeavesTheToolsOwnDefault() async throws {
        let runner = writing(#"{"a":"b"}"#)
        _ = try await provider(runner, model: "  ").complete(system: "S", user: "U", images: [], schema: schema)
        #expect(!(try call(runner)).arguments.contains("-m"))
    }

    @Test func eachPictureIsAFileOfItsOwnAndAnImageArgument() async throws {
        let runner = writing(#"{"a":"b"}"#)
        let first = Data([0xFF, 0xD8, 1])
        let second = Data([0xFF, 0xD8, 2])
        _ = try await provider(runner, model: "m").complete(system: "S", user: "U", images: [first, second], schema: schema)
        let call = try call(runner)
        let folder = call.workingDirectory.path
        #expect(call.arguments == [
            "exec", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only",
            "-c", "web_search=\"disabled\"", "--color", "never", "-C", folder, "-m", "m",
            "-i", "\(folder)/image-1.jpg", "-i", "\(folder)/image-2.jpg",
            "--output-schema", "\(folder)/schema.json", "-o", "\(folder)/answer.json", "--json", "-",
        ])
        #expect(call.files["image-1.jpg"] == first)
        #expect(call.files["image-2.jpg"] == second)
    }

    @Test func theSchemaIsInTheFolderAndNothingElseIsThereYet() async throws {
        let runner = writing(#"{"a":"b"}"#)
        _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
        let files = try call(runner).files
        #expect(files.keys.sorted() == ["schema.json"])
        #expect(files["schema.json"] == Data(schema.json.utf8))
    }

    @Test func theSystemTextABlankLineAndTheUserTextAreTheStandardInput() async throws {
        let runner = writing(#"{"a":"b"}"#)
        _ = try await provider(runner).complete(system: "Rules.", user: "Question?", images: [], schema: schema)
        #expect(try call(runner).inputText == "Rules.\n\nQuestion?")
    }

    @Test func theFolderIsNewEmptyUnderTheTemporaryFolderAndTheRealPath() async throws {
        let runner = writing(#"{"a":"b"}"#)
        let first = provider(runner)
        _ = try await first.complete(system: "S", user: "U", images: [], schema: schema)
        _ = try await first.complete(system: "S", user: "U", images: [], schema: schema)
        let folders = runner.calls.map(\.workingDirectory)
        #expect(folders[0] != folders[1])
        for folder in folders {
            #expect(folder.deletingLastPathComponent().lastPathComponent == "LeanMemoAI")
            // The request's own folder is gone by now; its parent is not, and shows whether the path was the real one.
            #expect(folder.deletingLastPathComponent().path == realPath(folder.deletingLastPathComponent()))
            #expect(!folder.path.hasPrefix("/var/"))
            #expect(folder.path.hasPrefix(realPath(FileManager.default.temporaryDirectory)))
            #expect(UUID(uuidString: folder.lastPathComponent) != nil)
        }
    }

    @Test func theEnvironmentIsBuiltAndTheTimeLimitIsSixHundredSeconds() async throws {
        let runner = writing(#"{"a":"b"}"#)
        _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
        let call = try call(runner)
        #expect(call.timeLimit == .seconds(600))
        #expect(Set(call.environment.keys) == ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "PATH"])
        #expect(call.environment["HOME"] == NSHomeDirectory())
        #expect(call.environment["USER"] == NSUserName())
        #expect(call.environment["LOGNAME"] == NSUserName())
        #expect(call.environment["TMPDIR"] == NSTemporaryDirectory())
        #expect(call.environment["LANG"] == "en_US.UTF-8")
        #expect(call.environment["PATH"] == "/Users/test/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    }

    @Test func theFolderIsRemovedAfterSuccess() async throws {
        let runner = writing(#"{"a":"b"}"#)
        _ = try await provider(runner).complete(system: "S", user: "U", images: [Data([1])], schema: schema)
        #expect(!FileManager.default.fileExists(atPath: try call(runner).workingDirectory.path))
    }

    @Test func theFolderIsRemovedAfterFailure() async throws {
        let runner = StubCommandRunner(CommandResult(exitCode: 1, error: "boom"))
        await #expect(throws: AIError.self) { try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema) }
        #expect(!FileManager.default.fileExists(atPath: try call(runner).workingDirectory.path))
    }

    @Test func theFolderIsRemovedWhenTheRequestIsCancelled() async throws {
        let runner = StubCommandRunner { _ in
            try await Task.sleep(for: .seconds(60))
            return CommandResult()
        }
        let provider = provider(runner)
        let schema = schema
        let task = Task { try await provider.complete(system: "S", user: "U", images: [Data([1])], schema: schema) }
        while runner.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let folder = try call(runner).workingDirectory
        #expect(FileManager.default.fileExists(atPath: folder.path))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: The answer

    @Test func theAnswerIsTheContentOfTheFileAndWarningsOnStandardErrorAreIgnored() async throws {
        let runner = writing(#"{"a":"ä b"}"#, output: "{\"type\":\"turn.completed\"}\n", error: "ERROR: this is only a warning\nusage limit warning\n")
        let answer = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
        #expect(String(decoding: answer, as: UTF8.self) == #"{"a":"ä b"}"#)
    }

    @Test func aMissingAnswerFileIsABadAnswer() async throws {
        await #expect(throws: AIError.badAnswer) { try await provider(writing(nil)).complete(system: "S", user: "U", images: [], schema: schema) }
    }

    @Test func anEmptyAnswerFileIsABadAnswer() async throws {
        await #expect(throws: AIError.badAnswer) { try await provider(writing("")).complete(system: "S", user: "U", images: [], schema: schema) }
        await #expect(throws: AIError.badAnswer) { try await provider(writing(" \n")).complete(system: "S", user: "U", images: [], schema: schema) }
    }

    // MARK: Failures

    private func failure(
        exitCode: Int32 = 1, output: String = "", error: String = ""
    ) async -> AIError? {
        let runner = StubCommandRunner(CommandResult(exitCode: exitCode, output: output, error: error))
        do {
            _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
            return nil
        } catch {
            return error as? AIError
        }
    }

    @Test func theMessageOfTheLastErrorEventIsWhatTheFailureSays() async {
        let output = """
            {"type":"thread.started","thread_id":"t"}
            {"type":"error","message":"first"}
            {"type":"turn.started"}
            {"type":"error","message":"second"}
            """
        #expect(await failure(output: output, error: "stderr words") == .toolFailed(.codex, message: "second"))
    }

    @Test func aTurnFailedEventKeepsItsMessageOneLevelDown() async {
        let output = #"{"type":"turn.failed","error":{"message":"the model broke"}}"#
        #expect(await failure(exitCode: 2, output: output) == .toolFailed(.codex, message: "the model broke"))
    }

    @Test func theLastOfTheErrorAndTurnFailedEventsWins() async {
        let output = """
            {"type":"turn.failed","error":{"message":"nested"}}
            {"type":"error","message":"flat"}
            """
        #expect(await failure(output: output) == .toolFailed(.codex, message: "flat"))
        #expect(await failure(output: output.split(separator: "\n").reversed().joined(separator: "\n")) == .toolFailed(.codex, message: "nested"))
    }

    @Test func eventsThatAreNotErrorsAndLinesThatAreNotJSONAreSkipped() async {
        let output = """
            {"type":"item.completed","item":{"message":"not an error"}}
            not json at all
            {"type":"error","message":"real"}
            {"type":"turn.completed","message":"after"}
            """
        #expect(await failure(output: output) == .toolFailed(.codex, message: "real"))
    }

    @Test func withoutAnErrorEventTheLastLineOfStandardErrorIsUsedAndCutToThreeHundredCharacters() async {
        #expect(await failure(error: "first\nlast one\n\n  \n") == .toolFailed(.codex, message: "last one"))
        let long = String(repeating: "x", count: 500)
        #expect(await failure(error: "a\n\(long)") == .toolFailed(.codex, message: String(repeating: "x", count: 300)))
    }

    @Test func aFailureWithNoWordsHasNoMessage() async {
        #expect(await failure(exitCode: 7) == .toolFailed(.codex, message: nil))
    }

    @Test(arguments: [
        "You've hit your usage limit. Try again later.", "Rate limit exceeded", "RATE LIMIT", "quota exhausted", "Insufficient Quota",
    ]) func aLimitIsRateLimited(message: String) async {
        let output = #"{"type":"error","message":"\#(message)"}"#
        #expect(await failure(output: output) == .rateLimited)
        #expect(await failure(error: message) == .rateLimited)
    }

    @Test(arguments: ["Authentication required", "authentication REQUIRED, please sign in", "Not logged in", "Login is required", "required: login"])
    func aMissingSignInIsNotSignedIn(message: String) async {
        let output = #"{"type":"error","message":"\#(message)"}"#
        #expect(await failure(output: output) == .notSignedIn(.codex))
        #expect(await failure(error: message) == .notSignedIn(.codex))
    }

    @Test func aToolThatCannotBeStartedIsNotFound() async {
        let runner = StubCommandRunner { _ in throw CommandError.launchFailed("no such file") }
        await #expect(throws: AIError.toolNotFound(.codex)) { try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema) }
    }

    @Test func moreOutputThanTheCapIsABadAnswer() async {
        let runner = StubCommandRunner { _ in throw CommandError.outputTooLarge }
        await #expect(throws: AIError.badAnswer) { try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema) }
    }

    @Test func aTimeoutIsPassedOn() async {
        let runner = StubCommandRunner { _ in throw AIError.timedOut }
        await #expect(throws: AIError.timedOut) { try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema) }
    }
}
