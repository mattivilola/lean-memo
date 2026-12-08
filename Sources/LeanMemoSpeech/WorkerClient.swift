// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization

public enum WorkerError: Error, Equatable, Sendable {
    case launchFailed(String)
    /// The worker ended through a signal, for example a crash in the model.
    case crashed(signal: Int32)
    case exitedWithStatus(Int32)
    /// A line on the worker's output was not a protocol event.
    case malformedOutput
    /// The worker exited cleanly without reporting `finished` or `failed`.
    case endedWithoutResult
}

/// Runs the worker executable as a child process and turns its output into a stream of events.
public struct WorkerClient: Sendable {
    /// How long a terminated worker gets to exit before it is killed.
    static let terminationGrace: Duration = .seconds(3)

    public init() {}

    /// Starts `executable`, sends it `job` and yields its events. `finished` and `failed` are yielded only after
    /// the process has exited, so a stream that ends normally always ended with one of them. Cancelling the
    /// consumer terminates the child.
    public func run(_ job: WorkerJob, executable: URL) -> AsyncThrowingStream<WorkerEvent, any Error> {
        AsyncThrowingStream { continuation in
            let run = WorkerRun(continuation: continuation)
            continuation.onTermination = { _ in run.terminate() }
            Task.detached(priority: .utility) { run.start(job, executable: executable) }
        }
    }
}

private final class WorkerRun: Sendable {
    private struct State {
        var process: Process?
        var cancelled = false
        var lineBuffer = Data()
        var result: WorkerEvent?
        var outputClosed = false
        var exit: (status: Int32, signalled: Bool)?
        var finished = false
    }

    private let continuation: AsyncThrowingStream<WorkerEvent, any Error>.Continuation
    private let state = Mutex(State())

    init(continuation: AsyncThrowingStream<WorkerEvent, any Error>.Continuation) {
        self.continuation = continuation
    }

    func start(_ job: WorkerJob, executable: URL) {
        let process = Process()
        process.executableURL = executable
        process.qualityOfService = .utility
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            receive(data)
        }
        process.terminationHandler = { [self] process in
            exited(status: process.terminationStatus, signalled: process.terminationReason == .uncaughtSignal)
        }
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            SpeechLog.worker.error("could not launch the worker: \(error.localizedDescription)")
            finish(throwing: WorkerError.launchFailed(error.localizedDescription))
            return
        }
        let cancelled = state.withLock { state in
            state.process = process
            return state.cancelled
        }
        if cancelled {
            terminate()
        } else if let line = try? WorkerCodec.line(job) {
            try? input.fileHandleForWriting.write(contentsOf: line)
        }
        try? input.fileHandleForWriting.close()
    }

    func terminate() {
        let process = state.withLock { state in
            state.cancelled = true
            return state.process
        }
        guard let process, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: WorkerClient.terminationGrace)
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    private func receive(_ data: Data) {
        var events: [WorkerEvent] = []
        var malformed = false
        let closed = state.withLock { state -> Bool in
            if data.isEmpty {
                state.outputClosed = true
            } else {
                state.lineBuffer.append(data)
                while let newline = state.lineBuffer.firstIndex(of: 0x0A) {
                    let line = state.lineBuffer[state.lineBuffer.startIndex..<newline]
                    state.lineBuffer.removeSubrange(state.lineBuffer.startIndex...newline)
                    guard let event = try? WorkerCodec.decode(WorkerEvent.self, from: Data(line)) else {
                        malformed = true
                        break
                    }
                    events.append(event)
                }
            }
            for event in events {
                switch event {
                case .progress: continue
                case .finished, .failed: state.result = event
                }
            }
            return state.outputClosed
        }
        for event in events {
            if case .progress = event { continuation.yield(event) }
        }
        if malformed {
            SpeechLog.worker.error("the worker wrote a line that is not a protocol event")
            finish(throwing: WorkerError.malformedOutput)
            terminate()
        } else if closed {
            conclude()
        }
    }

    private func exited(status: Int32, signalled: Bool) {
        state.withLock { $0.exit = (status, signalled) }
        conclude()
    }

    /// Runs once both the output and the process have ended.
    private func conclude() {
        let outcome = state.withLock { state -> (result: WorkerEvent?, exit: (status: Int32, signalled: Bool))? in
            guard state.outputClosed, let exit = state.exit else { return nil }
            return (state.result, exit)
        }
        guard let outcome else { return }
        switch (outcome.result, outcome.exit) {
        case (.failed?, _), (.finished?, (0, false)):
            if let result = outcome.result { continuation.yield(result) }
            finish(throwing: nil)
        case (_, (let signal, true)):
            SpeechLog.worker.error("the worker was terminated by signal \(signal, privacy: .public)")
            finish(throwing: WorkerError.crashed(signal: signal))
        case (_, (let status, false)) where status != 0:
            SpeechLog.worker.error("the worker exited with status \(status, privacy: .public)")
            finish(throwing: WorkerError.exitedWithStatus(status))
        default:
            SpeechLog.worker.error("the worker exited without a result")
            finish(throwing: WorkerError.endedWithoutResult)
        }
    }

    private func finish(throwing error: (any Error)?) {
        let alreadyFinished = state.withLock { state -> Bool in
            defer { state.finished = true }
            return state.finished
        }
        guard !alreadyFinished else { return }
        continuation.finish(throwing: error)
    }
}
