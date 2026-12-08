// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoSpeech

@Suite(.timeLimit(.minutes(1))) struct WorkerClientTests {
    private let job = WorkerJob(audioPath: "/a.m4a", modelPath: "/m.bin", vadModelPath: "/v.bin", language: .fixed("fi"), prompt: "Mikko")
    private let finished = WorkerEvent.finished(
        segments: [TranscriptSegment(track: .system, startMs: 0, endMs: 900, text: "Hei", language: "fi")],
        language: "fi", model: "fake", audioDurationMs: 1_000, elapsedMs: 10
    )

    private func line(_ event: WorkerEvent) throws -> String {
        String(decoding: try WorkerCodec.line(event).dropLast(), as: UTF8.self)
    }

    /// Writes an executable `/bin/sh` script. `$DIR` is the temporary directory the test runs in.
    private func script(_ body: String, in directory: URL) throws -> URL {
        let url = directory.appending(path: "worker-\(UUID().uuidString).sh")
        try "#!/bin/sh\nDIR='\(directory.path)'\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func collect(_ stream: AsyncThrowingStream<WorkerEvent, any Error>) async -> (events: [WorkerEvent], error: (any Error)?) {
        var events: [WorkerEvent] = []
        do {
            for try await event in stream { events.append(event) }
            return (events, nil)
        } catch {
            return (events, error)
        }
    }

    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    private func waitForFile(_ url: URL) async throws -> String {
        for _ in 0..<500 {
            if let text = try? String(contentsOf: url, encoding: .utf8), text.hasSuffix("\n") { return text }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private func waitUntilGone(_ pid: pid_t) async -> Bool {
        for _ in 0..<250 {
            if !isAlive(pid) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    @Test func normalRunDeliversProgressThenFinishedAndSendsTheJob() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script(
                """
                cat > "$DIR/job.json"
                echo '\(try line(.progress(fraction: 0.5)))'
                echo '\(try line(.progress(fraction: 1)))'
                echo '\(try line(finished))'
                """,
                in: directory
            )
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.error == nil)
            #expect(result.events == [.progress(fraction: 0.5), .progress(fraction: 1), finished])
            let sent = try WorkerCodec.decode(WorkerJob.self, from: Data(contentsOf: directory.appending(path: "job.json")))
            #expect(sent == job)
        }
    }

    @Test func failedEventEndsTheStreamNormallyEvenWithNonZeroExit() async throws {
        try await withTemporaryDirectory { directory in
            let failed = WorkerEvent.failed(message: "model missing")
            let executable = try script("cat >/dev/null\necho '\(try line(failed))'\nexit 1", in: directory)
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.error == nil)
            #expect(result.events == [failed])
        }
    }

    @Test func crashMidwayEndsWithTheSignal() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("cat >/dev/null\necho '\(try line(.progress(fraction: 0.3)))'\nkill -SEGV $$\nsleep 5", in: directory)
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.events == [.progress(fraction: 0.3)])
            #expect(result.error as? WorkerError == .crashed(signal: SIGSEGV))
        }
    }

    @Test func crashAfterFinishedIsStillAnError() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("cat >/dev/null\necho '\(try line(finished))'\nkill -SEGV $$\nsleep 5", in: directory)
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.events.isEmpty)
            #expect(result.error as? WorkerError == .crashed(signal: SIGSEGV))
        }
    }

    @Test func nonZeroExitWithoutResult() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("cat >/dev/null\nexit 3", in: directory)
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.error as? WorkerError == .exitedWithStatus(3))
        }
    }

    @Test func nonZeroExitAfterFinishedIsAnError() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("cat >/dev/null\necho '\(try line(finished))'\nexit 2", in: directory)
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.error as? WorkerError == .exitedWithStatus(2))
        }
    }

    @Test func cleanExitWithoutResult() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("cat >/dev/null\necho '\(try line(.progress(fraction: 0.1)))'", in: directory)
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.events == [.progress(fraction: 0.1)])
            #expect(result.error as? WorkerError == .endedWithoutResult)
        }
    }

    @Test func garbageOutputFailsAndTheChildIsStopped() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("echo $$ > \"$DIR/pid\"\necho 'this is not json'\nexec sleep 60", in: directory)
            let result = await collect(WorkerClient().run(job, executable: executable))
            #expect(result.error as? WorkerError == .malformedOutput)
            let pid = try #require(pid_t(try await waitForFile(directory.appending(path: "pid")).trimmingCharacters(in: .whitespacesAndNewlines)))
            #expect(await waitUntilGone(pid))
        }
    }

    @Test func missingExecutableFailsToLaunch() async throws {
        let result = await collect(WorkerClient().run(job, executable: URL(fileURLWithPath: "/nonexistent/worker")))
        guard case .launchFailed? = result.error as? WorkerError else {
            Issue.record("expected launchFailed, got \(String(describing: result.error))")
            return
        }
        #expect(result.events.isEmpty)
    }

    @Test func cancellingTheConsumerTerminatesTheChild() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("echo $$ > \"$DIR/pid\"\necho '\(try line(.progress(fraction: 0.1)))'\nexec sleep 60", in: directory)
            let stream = WorkerClient().run(job, executable: executable)
            let consumer = Task { await collect(stream) }
            let pid = try #require(pid_t(try await waitForFile(directory.appending(path: "pid")).trimmingCharacters(in: .whitespacesAndNewlines)))
            #expect(isAlive(pid))
            consumer.cancel()
            _ = await consumer.value
            #expect(await waitUntilGone(pid))
        }
    }

    @Test func abandoningTheStreamTerminatesTheChild() async throws {
        try await withTemporaryDirectory { directory in
            let executable = try script("echo $$ > \"$DIR/pid\"\necho '\(try line(.progress(fraction: 0.1)))'\nexec sleep 60", in: directory)
            var stream: AsyncThrowingStream<WorkerEvent, any Error>? = WorkerClient().run(job, executable: executable)
            var iterator = stream?.makeAsyncIterator()
            #expect(try await iterator?.next() == .progress(fraction: 0.1))
            let pid = try #require(pid_t(try await waitForFile(directory.appending(path: "pid")).trimmingCharacters(in: .whitespacesAndNewlines)))
            iterator = nil
            stream = nil
            #expect(await waitUntilGone(pid))
        }
    }
}
