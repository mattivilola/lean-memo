// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoAI

/// Runs real, harmless system programs: `cat`, `sh`, `env`, `pwd`, `sleep`. Nothing here starts an AI tool.
@Suite struct ProcessCommandRunnerTests {
    private let cat = URL(filePath: "/bin/cat")
    private let sh = URL(filePath: "/bin/sh")
    private let temporary = FileManager.default.temporaryDirectory

    private func run(
        _ executable: URL, _ arguments: [String] = [], environment: [String: String] = [:], input: String? = nil,
        timeLimit: Duration = .seconds(20), runner: ProcessCommandRunner = ProcessCommandRunner()
    ) async throws -> (result: CommandResult, output: String, error: String) {
        let result = try await runner.run(
            executable, arguments: arguments, workingDirectory: temporary, environment: environment, input: input.map { Data($0.utf8) },
            timeLimit: timeLimit)
        return (result, String(decoding: result.standardOutput, as: UTF8.self), String(decoding: result.standardError, as: UTF8.self))
    }

    @Test func inputGoesToOutputAndEndsWhenItIsClosed() async throws {
        let ran = try await run(cat, input: "hello\nworld")
        #expect(ran.output == "hello\nworld")
        #expect(ran.result.exitCode == 0)
    }

    @Test func noInputClosesStandardInputAtOnce() async throws {
        let ran = try await run(cat)
        #expect(ran.output.isEmpty)
        #expect(ran.result.exitCode == 0)
    }

    @Test func aLargeInputIsWrittenWhileTheProgramReadsItAndEchoesIt() async throws {
        let text = String(repeating: "0123456789abcdef", count: 100_000)
        let ran = try await run(cat, input: text)
        #expect(ran.output == text)
    }

    @Test func theExitCodeAndStandardErrorAreReturned() async throws {
        let ran = try await run(sh, ["-c", "echo out; echo oops >&2; exit 3"])
        #expect(ran.result.exitCode == 3)
        #expect(ran.output == "out\n")
        #expect(ran.error == "oops\n")
    }

    @Test func argumentsArePassedAsTheyAreWithoutAShell() async throws {
        let ran = try await run(URL(filePath: "/bin/echo"), ["$HOME", "a b", "*", ";", "\"quoted\""])
        #expect(ran.output == "$HOME a b * ; \"quoted\"\n")
    }

    @Test func theEnvironmentIsExactlyTheOneGivenAndNothingIsInherited() async throws {
        let ran = try await run(URL(filePath: "/usr/bin/env"), environment: ["LEANMEMO_ONE": "1", "LEANMEMO_TWO": "two words"])
        let lines = ran.output.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("__CF_USER_TEXT_ENCODING") }
        #expect(lines.sorted() == ["LEANMEMO_ONE=1", "LEANMEMO_TWO=two words"])
    }

    @Test func theProgramRunsInTheWorkingDirectory() async throws {
        let directory = temporary.appending(path: "LeanMemoAITests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try await ProcessCommandRunner().run(
            URL(filePath: "/bin/pwd"), arguments: [], workingDirectory: directory, environment: [:], input: nil, timeLimit: .seconds(20))
        #expect(String(decoding: result.standardOutput, as: UTF8.self).trimmingCharacters(in: .newlines) == realPath(directory))
    }

    @Test func aProgramThatIsNotThereCannotBeStarted() async throws {
        await #expect(throws: CommandError.self) { try await run(URL(filePath: "/nonexistent/leanmemo-tool")) }
    }

    @Test func theTimeLimitKillsTheProgramAndIsATimeout() async throws {
        let start = ContinuousClock.now
        await #expect(throws: AIError.timedOut) { try await run(URL(filePath: "/bin/sleep"), ["30"], timeLimit: .milliseconds(300)) }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func cancellingTheTaskKillsTheProgram() async throws {
        let sleep = URL(filePath: "/bin/sleep")
        let temporary = temporary
        let start = ContinuousClock.now
        let task = Task {
            try await ProcessCommandRunner().run(
                sleep, arguments: ["30"], workingDirectory: temporary, environment: [:], input: nil, timeLimit: .seconds(60))
        }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func aTaskThatIsAlreadyCancelledStartsNothing() async throws {
        let sleep = URL(filePath: "/bin/sleep")
        let temporary = temporary
        let start = ContinuousClock.now
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await ProcessCommandRunner().run(
                sleep, arguments: ["30"], workingDirectory: temporary, environment: [:], input: nil, timeLimit: .seconds(60))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func aProgramThatIgnoresTheTerminationSignalIsKilledAfterTwoSeconds() async throws {
        let start = ContinuousClock.now
        await #expect(throws: AIError.timedOut) {
            try await run(sh, ["-c", "trap '' TERM; exec sleep 30"], timeLimit: .milliseconds(300))
        }
        let elapsed = ContinuousClock.now - start
        #expect(elapsed >= .seconds(2) && elapsed < .seconds(15))
    }

    @Test func moreOutputThanTheCapIsAnError() async throws {
        let runner = ProcessCommandRunner(outputLimit: 1_000)
        await #expect(throws: CommandError.outputTooLarge) { try await run(sh, ["-c", "head -c 5000 /dev/zero"], runner: runner) }
        await #expect(throws: CommandError.outputTooLarge) { try await run(sh, ["-c", "head -c 5000 /dev/zero >&2"], runner: runner) }
    }

    @Test func outputWithinTheCapIsReturnedWhole() async throws {
        let runner = ProcessCommandRunner(outputLimit: 1_000)
        let ran = try await run(sh, ["-c", "head -c 1000 /dev/zero | tr '\\0' x"], runner: runner)
        #expect(ran.output.count == 1_000)
    }

    @Test func theCapIsSixteenMegabytes() async throws {
        let runner = ProcessCommandRunner()
        let ran = try await run(sh, ["-c", "head -c 16777216 /dev/zero | tr '\\0' x"], runner: runner)
        #expect(ran.output.count == 16 * 1024 * 1024)
        await #expect(throws: CommandError.outputTooLarge) { try await run(sh, ["-c", "head -c 16777217 /dev/zero"], runner: runner) }
    }

    @Test func somethingTheProgramStartedThatKeepsItsOutputOpenDoesNotHoldTheResult() async throws {
        let start = ContinuousClock.now
        let ran = try await run(sh, ["-c", "sleep 30 & echo done"])
        #expect(ran.output == "done\n")
        #expect(ContinuousClock.now - start < .seconds(15))
    }
}
