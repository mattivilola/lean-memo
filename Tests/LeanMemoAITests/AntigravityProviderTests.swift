// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoAI

/// Runs `AntigravityProvider` against a stub runner. Nothing here starts the real `agy`.
@Suite struct AntigravityProviderTests {
    private let schema = ResponseSchema(name: "reply", json: #"{"type":"object","properties":{"a":{"type":"string"}},"required":["a"],"additionalProperties":false}"#)
    private let success = #"{"event":"result","result":{"status":"SUCCESS","structured_output":{"a":"b"}}}"#

    private func provider(_ runner: StubCommandRunner, model: String = "") -> AntigravityProvider {
        AntigravityProvider(executable: fakeTool, model: model, runner: runner)
    }

    private func call(_ runner: StubCommandRunner) throws -> StubCommandRunner.Call {
        try #require(runner.calls.first)
    }

    private func settings(of call: StubCommandRunner.Call) throws -> [String: Any] {
        let index = try #require(call.arguments.firstIndex(of: "--settings"))
        return try #require(JSONSerialization.jsonObject(with: Data(call.arguments[index + 1].utf8)) as? [String: Any])
    }

    /// The content of the one user message the tool was given.
    private func content(of call: StubCommandRunner.Call) throws -> String {
        let input = try #require(call.input)
        #expect(input.last == 0x0A)
        let line = try #require(JSONSerialization.jsonObject(with: input) as? [String: Any])
        #expect(line["event"] as? String == "user")
        #expect(String(decoding: input, as: UTF8.self).split(separator: "\n").count == 1)
        return try #require((line["message"] as? [String: Any])?["content"] as? String)
    }

    @Test func theArgumentsAreExactlyThoseOfTheVerifiedCommandLine() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
        let call = try call(runner)
        let folder = call.workingDirectory.path
        #expect(call.executable == fakeTool)
        #expect(call.arguments == [
            "--print=", "--input-format", "stream-json", "--output-format", "stream-json", "--json-schema", "\(folder)/schema.json",
            "--settings", #"{"agentMode":"","toolPermission":"strict"}"#, "--disable-slash-commands", "--print-timeout", "600s",
        ])
    }

    @Test func aModelIsAskedForAtTheEnd() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(runner, model: " gemini-3 ").complete(system: "S", user: "U", images: [], schema: schema)
        let arguments = try call(runner).arguments
        #expect(arguments.suffix(2) == ["--model", "gemini-3"])
        #expect(arguments.count == 14)
    }

    @Test func anEmptyModelLeavesTheToolsOwnDefault() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(runner, model: "").complete(system: "S", user: "U", images: [], schema: schema)
        #expect(!(try call(runner)).arguments.contains("--model"))
    }

    @Test func theToolRunsInTheRequestsFolderWhichHoldsTheSchema() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
        let call = try call(runner)
        #expect(call.workingDirectory.deletingLastPathComponent().lastPathComponent == "LeanMemoAI")
        #expect(call.workingDirectory.deletingLastPathComponent().path == realPath(call.workingDirectory.deletingLastPathComponent()))
        #expect(!call.workingDirectory.path.hasPrefix("/var/"))
        #expect(call.files.keys.sorted() == ["schema.json"])
        #expect(call.files["schema.json"] == Data(schema.json.utf8))
        #expect(call.timeLimit == .seconds(600))
    }

    @Test func theStandardInputIsOneLineWithTheSystemTextABlankLineAndTheUserText() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(runner).complete(system: "Rules \"quoted\".", user: "Question?\nSecond line", images: [], schema: schema)
        #expect(try content(of: call(runner)) == "Rules \"quoted\".\n\nQuestion?\nSecond line")
    }

    @Test func theEnvironmentIsBuilt() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
        let environment = try call(runner).environment
        #expect(Set(environment.keys) == ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "PATH"])
        #expect(environment["PATH"]?.hasPrefix("/Users/test/.local/bin:/opt/homebrew/bin:") == true)
    }

    // MARK: Pictures

    @Test func aRequestWithPicturesLetsTheToolReadItsFolderAndNothingElse() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        let picture = Data([0xFF, 0xD8, 9])
        _ = try await provider(runner).complete(system: "S", user: "U", images: [picture], schema: schema)
        let call = try call(runner)
        let folder = call.workingDirectory.path
        #expect(call.files["image-1.jpg"] == picture)
        let settings = try settings(of: call)
        #expect(settings["agentMode"] as? String == "")
        #expect(settings["toolPermission"] as? String == "request-review")
        let permissions = try #require(settings["permissions"] as? [String: Any])
        #expect(permissions["allow"] as? [String] == ["read_file(\(folder))"])
        #expect(permissions["deny"] as? [String] == ["command(*)", "write_file(*)", "read_url(*)", "execute_url(*)", "download_url(*)", "mcp(*)"])
        #expect(Set(settings.keys) == ["agentMode", "toolPermission", "permissions"])
    }

    @Test func theUserTextNamesTheFileOfOnePicture() async throws {
        let runner = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(runner).complete(system: "S", user: "U", images: [Data([1])], schema: schema)
        #expect(try content(of: call(runner)) == """
            S

            U

            The picture is in the file @image-1.jpg. Do not mention the file or its path in your answer.
            """)
    }

    @Test func theUserTextNamesEveryPicture() async throws {
        let two = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(two).complete(system: "S", user: "U", images: [Data([1]), Data([2])], schema: schema)
        #expect(try content(of: call(two)).hasSuffix("\n\nThe pictures are in the files @image-1.jpg and @image-2.jpg. Do not mention the file or its path in your answer."))
        let three = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(three).complete(system: "S", user: "U", images: [Data([1]), Data([2]), Data([3])], schema: schema)
        #expect(try content(of: call(three)).hasSuffix("The pictures are in the files @image-1.jpg, @image-2.jpg and @image-3.jpg. Do not mention the file or its path in your answer."))
        #expect(try call(three).files.keys.sorted() == ["image-1.jpg", "image-2.jpg", "image-3.jpg", "schema.json"])
    }

    // MARK: The folder

    @Test func theFolderIsRemovedAfterSuccessFailureAndCancellation() async throws {
        let ok = StubCommandRunner(CommandResult(output: success))
        _ = try await provider(ok).complete(system: "S", user: "U", images: [Data([1])], schema: schema)
        #expect(!FileManager.default.fileExists(atPath: try call(ok).workingDirectory.path))

        let failing = StubCommandRunner(CommandResult(exitCode: 1, error: "boom"))
        await #expect(throws: AIError.self) { try await provider(failing).complete(system: "S", user: "U", images: [], schema: schema) }
        #expect(!FileManager.default.fileExists(atPath: try call(failing).workingDirectory.path))

        let slow = StubCommandRunner { _ in
            try await Task.sleep(for: .seconds(60))
            return CommandResult()
        }
        let slowProvider = provider(slow)
        let slowSchema = schema
        let task = Task { try await slowProvider.complete(system: "S", user: "U", images: [Data([1])], schema: slowSchema) }
        while slow.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let folder = try call(slow).workingDirectory
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: The answer

    @Test func theAnswerIsTheStructuredOutputOfTheLastResultLine() async throws {
        let output = """
            {"event":"assistant","message":{"content":"thinking"}}
            not json
            {"event":"result","result":{"status":"SUCCESS","structured_output":{"a":"old"}}}
            {"event":"result","result":{"status":"SUCCESS","structured_output":{"a":"ä","n":[1,2]}}}
            """
        let answer = try await provider(StubCommandRunner(CommandResult(output: output, error: "warnings are ignored")))
            .complete(system: "S", user: "U", images: [], schema: schema)
        let object = try #require(JSONSerialization.jsonObject(with: answer) as? [String: Any])
        #expect(object["a"] as? String == "ä")
        #expect(object["n"] as? [Int] == [1, 2])
    }

    @Test func successWithoutAnAnswerIsABadAnswer() async {
        let output = #"{"event":"result","result":{"status":"SUCCESS"}}"#
        await #expect(throws: AIError.badAnswer) {
            try await provider(StubCommandRunner(CommandResult(output: output))).complete(system: "S", user: "U", images: [], schema: schema)
        }
    }

    @Test func noResultLineAtAllIsABadAnswerWhenTheToolEndedWell() async {
        await #expect(throws: AIError.badAnswer) {
            try await provider(StubCommandRunner(CommandResult(output: "{\"event\":\"assistant\"}\n"))).complete(system: "S", user: "U", images: [], schema: schema)
        }
    }

    // MARK: Failures

    private func failure(exitCode: Int32 = 0, output: String = "", error: String = "") async -> AIError? {
        let runner = StubCommandRunner(CommandResult(exitCode: exitCode, output: output, error: error))
        do {
            _ = try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema)
            return nil
        } catch {
            return error as? AIError
        }
    }

    private func result(_ status: String, error: String? = nil) -> String {
        let error = error.map { #","error":"\#($0)""# } ?? ""
        return #"{"event":"result","result":{"status":"\#(status)"\#(error)}}"#
    }

    @Test(arguments: ["ERROR", "CANCELED", "INTERRUPTED", "SOMETHING_NEW"]) func anyStatusButSuccessIsAFailureWithTheToolsMessage(status: String) async {
        #expect(await failure(output: result(status, error: "it broke")) == .toolFailed(.antigravity, message: "it broke"))
        #expect(await failure(exitCode: 3, output: result(status, error: "it broke")) == .toolFailed(.antigravity, message: "it broke"))
    }

    @Test func withoutAnErrorTextTheLastLineOfStandardErrorIsUsed() async {
        #expect(await failure(output: result("ERROR"), error: "one\ntwo words\n\n") == .toolFailed(.antigravity, message: "two words"))
        #expect(await failure(output: result("ERROR", error: "")) == .toolFailed(.antigravity, message: nil))
        #expect(await failure(exitCode: 1, error: "crashed\n") == .toolFailed(.antigravity, message: "crashed"))
    }

    @Test func aMessageIsCutToThreeHundredCharacters() async {
        let long = String(repeating: "y", count: 400)
        #expect(await failure(output: result("ERROR", error: long)) == .toolFailed(.antigravity, message: String(repeating: "y", count: 300)))
    }

    @Test(arguments: ["Quota exceeded for this model", "usage limit reached", "Rate Limit"]) func aLimitIsRateLimited(message: String) async {
        #expect(await failure(output: result("ERROR", error: message)) == .rateLimited)
        #expect(await failure(exitCode: 1, error: message) == .rateLimited)
    }

    @Test(arguments: ["Authentication required", "You are not logged in", "Login required"]) func aMissingSignInIsNotSignedIn(message: String) async {
        #expect(await failure(output: result("ERROR", error: message)) == .notSignedIn(.antigravity))
        #expect(await failure(exitCode: 1, error: message) == .notSignedIn(.antigravity))
    }

    @Test func aToolThatCannotBeStartedIsNotFound() async {
        let runner = StubCommandRunner { _ in throw CommandError.launchFailed("gone") }
        await #expect(throws: AIError.toolNotFound(.antigravity)) { try await provider(runner).complete(system: "S", user: "U", images: [], schema: schema) }
    }

    @Test func moreOutputThanTheCapIsABadAnswerAndATimeoutIsPassedOn() async {
        let large = StubCommandRunner { _ in throw CommandError.outputTooLarge }
        await #expect(throws: AIError.badAnswer) { try await provider(large).complete(system: "S", user: "U", images: [], schema: schema) }
        let slow = StubCommandRunner { _ in throw AIError.timedOut }
        await #expect(throws: AIError.timedOut) { try await provider(slow).complete(system: "S", user: "U", images: [], schema: schema) }
    }
}
