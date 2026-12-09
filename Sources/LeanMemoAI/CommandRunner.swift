// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Synchronization

/// What a program printed and how it ended.
public struct CommandResult: Equatable, Sendable {
    public var exitCode: Int32
    public var standardOutput: Data
    public var standardError: Data

    public init(exitCode: Int32, standardOutput: Data = Data(), standardError: Data = Data()) {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}

/// Why a program could not be run to the end. A time limit that passes is `AIError.timedOut`.
public enum CommandError: Error, Equatable, Sendable {
    /// The program could not be started.
    case launchFailed(String)
    /// The program printed more than the cap allows.
    case outputTooLarge
}

/// Runs one program. There is no shell: the arguments are passed as they are.
public protocol CommandRunner: Sendable {
    /// Runs `executable` with exactly `environment` (nothing is inherited), writes `input` to its standard input and closes it, and
    /// returns when the program has ended. Cancelling the calling task, or the time limit, terminates the program.
    func run(
        _ executable: URL, arguments: [String], workingDirectory: URL, environment: [String: String], input: Data?, timeLimit: Duration
    ) async throws -> CommandResult
}

/// Runs a program as a child process. Standard output and standard error are each capped; more is `CommandError.outputTooLarge`.
public struct ProcessCommandRunner: CommandRunner {
    /// How long a terminated program gets to exit before it is killed.
    static let terminationGrace: Duration = .seconds(2)
    /// How long the output of a program that has ended may stay open, because something it started still holds it.
    static let drainGrace: Duration = .seconds(2)

    private let outputLimit: Int

    public init(outputLimit: Int = 16 * 1024 * 1024) {
        self.outputLimit = outputLimit
    }

    public func run(
        _ executable: URL, arguments: [String], workingDirectory: URL, environment: [String: String], input: Data?, timeLimit: Duration
    ) async throws -> CommandResult {
        let run = CommandRun(outputLimit: outputLimit)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                run.start(
                    executable, arguments: arguments, workingDirectory: workingDirectory, environment: environment, input: input,
                    timeLimit: timeLimit, continuation: continuation)
            }
        } onCancel: {
            run.cancel()
        }
    }
}

private final class CommandRun: Sendable {
    private struct State {
        var process: Process?
        var continuation: CheckedContinuation<CommandResult, any Error>?
        var cancelled = false
        var timedOut = false
        var overflowed = false
        var output = Data()
        var error = Data()
        var outputClosed = false
        var errorClosed = false
        var exitCode: Int32?
        var timer: Task<Void, Never>?
        var readers: [FileHandle] = []
    }

    private let outputLimit: Int
    private let state = Mutex(State())

    init(outputLimit: Int) {
        self.outputLimit = outputLimit
    }

    func start(
        _ executable: URL, arguments: [String], workingDirectory: URL, environment: [String: String], input: Data?, timeLimit: Duration,
        continuation: CheckedContinuation<CommandResult, any Error>
    ) {
        let cancelled = state.withLock { state in
            state.continuation = continuation
            return state.cancelled
        }
        if cancelled {
            finish(throwing: CancellationError())
            return
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = environment
        process.qualityOfService = .userInitiated
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        stdout.fileHandleForReading.readabilityHandler = { [self] handle in receive(handle, isOutput: true) }
        stderr.fileHandleForReading.readabilityHandler = { [self] handle in receive(handle, isOutput: false) }
        process.terminationHandler = { [self] process in exited(process.terminationStatus) }
        do {
            try process.run()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            finish(throwing: CommandError.launchFailed(error.localizedDescription))
            return
        }
        let timer = Task { [self] in
            try? await Task.sleep(for: timeLimit)
            guard !Task.isCancelled else { return }
            state.withLock { $0.timedOut = true }
            terminate()
        }
        let (cancelledSinceStart, alreadyEnded) = state.withLock { state in
            state.process = process
            state.timer = timer
            state.readers = [stdout.fileHandleForReading, stderr.fileHandleForReading]
            return (state.cancelled, state.continuation == nil)
        }
        // A program that ended before this point has already ended the run, which could not stop a timer that did not exist yet.
        if alreadyEnded { timer.cancel() }
        if cancelledSinceStart { terminate() }
        // The program may not read its input until it has started, and a transcript is larger than a pipe holds, so it is written
        // on its own thread. A program that ended early closes the pipe; that is not an error here.
        let writer = stdin.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        Task.detached(priority: .utility) {
            if let input { try? writer.write(contentsOf: input) }
            try? writer.close()
        }
    }

    func cancel() {
        state.withLock { $0.cancelled = true }
        terminate()
    }

    /// Asks the program to end and, when it does not, kills it.
    private func terminate() {
        let process = state.withLock { $0.process }
        guard let process, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: ProcessCommandRunner.terminationGrace)
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    private func receive(_ handle: FileHandle, isOutput: Bool) {
        let data = handle.availableData
        if data.isEmpty { handle.readabilityHandler = nil }
        let overflowed = state.withLock { state -> Bool in
            if data.isEmpty {
                if isOutput { state.outputClosed = true } else { state.errorClosed = true }
            } else if !state.overflowed {
                if isOutput { state.output.append(data) } else { state.error.append(data) }
                if state.output.count > outputLimit || state.error.count > outputLimit { state.overflowed = true }
            }
            return state.overflowed
        }
        if overflowed { terminate() }
        concludeIfDone()
    }

    private func exited(_ exitCode: Int32) {
        state.withLock { $0.exitCode = exitCode }
        if concludeIfDone() { return }
        // Something the program started may keep its output open; what it printed before it ended has been read by now.
        Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(for: ProcessCommandRunner.drainGrace)
            conclude()
        }
    }

    @discardableResult
    private func concludeIfDone() -> Bool {
        let isDone = state.withLock { $0.exitCode != nil && $0.outputClosed && $0.errorClosed }
        if isDone { conclude() }
        return isDone
    }

    /// Ends the run once, with what has been read so far.
    private func conclude() {
        let outcome = state.withLock { state -> (CheckedContinuation<CommandResult, any Error>, Result<CommandResult, any Error>, [FileHandle])? in
            guard let continuation = state.continuation, let exitCode = state.exitCode else { return nil }
            state.continuation = nil
            state.timer?.cancel()
            let result: Result<CommandResult, any Error>
            if state.cancelled {
                result = .failure(CancellationError())
            } else if state.timedOut {
                result = .failure(AIError.timedOut)
            } else if state.overflowed {
                result = .failure(CommandError.outputTooLarge)
            } else {
                result = .success(CommandResult(exitCode: exitCode, standardOutput: state.output, standardError: state.error))
            }
            return (continuation, result, state.readers)
        }
        guard let (continuation, result, readers) = outcome else { return }
        for reader in readers { reader.readabilityHandler = nil }
        continuation.resume(with: result)
    }

    private func finish(throwing error: any Error) {
        let continuation = state.withLock { state -> CheckedContinuation<CommandResult, any Error>? in
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume(throwing: error)
    }
}
