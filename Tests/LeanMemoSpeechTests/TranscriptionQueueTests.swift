// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Synchronization
import Testing
@testable import LeanMemoSpeech

/// A value shared with closures that outlive the call, guarded by a lock.
private final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) { mutex = Mutex(value) }

    func withLock<Result>(_ body: (inout Value) -> sending Result) -> sending Result { mutex.withLock { body(&$0) } }
}

/// Stands in for the worker executable: answers each job the way the test scripted it.
private final class FakeWorker: Sendable {
    enum Behavior: Sendable {
        case finish
        /// The worker reports `failed`.
        case fail
        /// The worker dies without a result.
        case crash
        /// The worker runs until it is cancelled.
        case hang
    }

    private struct State {
        var jobs: [WorkerJob] = []
        var script: [Behavior] = []
        var fallback = Behavior.finish
        var active = 0
        var peak = 0
        var cancelled = 0
    }

    private let state = Mutex(State())

    var jobs: [WorkerJob] { state.withLock { $0.jobs } }
    var peak: Int { state.withLock { $0.peak } }
    var cancelled: Int { state.withLock { $0.cancelled } }

    /// The behaviours of the next jobs, then `fallback` for every job after them.
    func script(_ script: [Behavior], then fallback: Behavior = .finish) {
        state.withLock { state in
            state.script = script
            state.fallback = fallback
        }
    }

    func run(_ job: WorkerJob) -> AsyncThrowingStream<WorkerEvent, any Error> {
        let behavior = state.withLock { state -> Behavior in
            state.jobs.append(job)
            state.active += 1
            state.peak = max(state.peak, state.active)
            return state.script.isEmpty ? state.fallback : state.script.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { [self] reason in
                state.withLock { state in
                    state.active -= 1
                    if case .cancelled = reason { state.cancelled += 1 }
                }
            }
            continuation.yield(.progress(fraction: 0.5))
            switch behavior {
            case .finish:
                continuation.yield(.finished(
                    segments: [
                        TranscriptSegment(track: .microphone, startMs: 0, endMs: 900, text: "Hei", language: "fi"),
                        TranscriptSegment(track: .system, startMs: 1_000, endMs: 2_000, text: "Moi", language: "fi"),
                    ],
                    language: "fi", model: "fake-model", audioDurationMs: 2_000, elapsedMs: 10))
                continuation.finish()
            case .fail:
                continuation.yield(.failed(message: "no"))
                continuation.finish()
            case .crash:
                continuation.finish(throwing: WorkerError.crashed(signal: 11))
            case .hang:
                break
            }
        }
    }
}

private func waitUntil(timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// A library in a temporary folder, a queue over it and a fake worker.
private final class Harness: Sendable {
    let root: URL
    let store: SessionStore
    let worker = FakeWorker()
    let models = Locked<SpeechModelURLs?>(SpeechModelURLs(recognition: URL(filePath: "/models/speech.bin"), voiceActivity: URL(filePath: "/models/vad.bin")))
    let options = Locked(TranscriptionQueue.Options(language: .auto, prompt: nil))
    let states = Locked<[TranscriptionQueueState]>([])
    let queue: TranscriptionQueue

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "LeanMemoQueueTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        let worker = worker
        let models = models
        let options = options
        let states = states
        queue = TranscriptionQueue(
            models: { models.withLock { $0 } }, options: { options.withLock { $0 } }, worker: { worker.run($0) },
            publish: { state in states.withLock { $0.append(state) } })
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    var library: TranscriptionLibrary { TranscriptionLibrary(store: store) }
    var lastState: TranscriptionQueueState { states.withLock { $0.last } ?? .idle }

    /// A finished recording that waits for its transcript. `offset` is seconds after the start of the test day.
    @discardableResult
    func addSession(_ title: String, at offset: TimeInterval, audio: Bool = true) throws -> Int64 {
        let start = Date(timeIntervalSince1970: 1_796_738_400 + offset)
        let session = try store.createSession(kind: .note, appID: nil, appName: nil, title: title, startedAt: start, calendar: calendar)
        let id = try #require(session.id)
        if audio {
            try Data("audio".utf8).write(to: store.storage.url(forRelativePath: session.folderPath).appending(path: "audio.m4a"))
            try store.setAudioFile("audio.m4a", for: id)
        }
        try store.finishSession(id: id, endedAt: start.addingTimeInterval(60))
        return id
    }

    func status(_ id: Int64) throws -> Session.TranscriptStatus {
        try #require(try store.session(id: id)).transcriptStatus
    }

    func titles(of jobs: [WorkerJob]) -> [String] {
        jobs.compactMap { job in
            ["First", "Second", "Third", "Old", "New"].first { job.audioPath.contains(" \($0)/") }
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct TranscriptionQueueTests {
    @Test func transcribesOldestFirstAndOneAtATime() async throws {
        let harness = try Harness()
        let third = try harness.addSession("Third", at: 300)
        let first = try harness.addSession("First", at: 100)
        let second = try harness.addSession("Second", at: 200)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        #expect(harness.titles(of: harness.worker.jobs) == ["First", "Second", "Third"])
        #expect(harness.worker.peak == 1)
        for id in [first, second, third] { #expect(try harness.status(id) == .done) }
        #expect(harness.lastState == .idle)
    }

    @Test func savesTheSegmentsLanguageAndModel() async throws {
        let harness = try Harness()
        let id = try harness.addSession("First", at: 0)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        let segments = try harness.store.segments(for: id)
        #expect(segments.map(\.track) == [.microphone, .system])
        #expect(segments.map(\.text) == ["Hei", "Moi"])
        #expect(segments.map(\.startMs) == [0, 1_000])
        #expect(segments.map(\.endMs) == [900, 2_000])
        #expect(segments.allSatisfy { $0.sessionID == id && $0.language == "fi" })
        let session = try #require(try harness.store.session(id: id))
        #expect(session.transcriptLanguage == "fi")
        #expect(session.transcriptModel == "fake-model")
    }

    @Test func givesTheWorkerTheModelLanguageAndVocabulary() async throws {
        let harness = try Harness()
        harness.options.withLock { $0 = TranscriptionQueue.Options(language: .fixed("fi"), prompt: "Mikko, Leanmemo") }
        try harness.addSession("First", at: 0)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        let job = try #require(harness.worker.jobs.first)
        #expect(job.modelPath == "/models/speech.bin")
        #expect(job.vadModelPath == "/models/vad.bin")
        #expect(job.language == .fixed("fi"))
        #expect(job.prompt == "Mikko, Leanmemo")
        #expect(job.audioPath.hasSuffix("/audio.m4a"))
    }

    @Test func showsTheRunningJobAndHowFarTheBatchHasCome() async throws {
        let harness = try Harness()
        let first = try harness.addSession("First", at: 0)
        let second = try harness.addSession("Second", at: 10)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        let states = harness.states.withLock { $0 }
        let running = states.filter { $0.running != nil }
        #expect(running.contains { $0.running == .init(sessionID: first, fraction: 0.5) && $0.waiting == 1 && $0.finished == 0 })
        #expect(running.contains { $0.running == .init(sessionID: second, fraction: 0.5) && $0.waiting == 0 && $0.finished == 1 })
        #expect(states.last == .idle)
    }

    @Test func aRecordingStopsTheRunningJobAndQueuesItAgain() async throws {
        let harness = try Harness()
        let id = try harness.addSession("First", at: 0)
        harness.worker.script([.hang])
        await harness.queue.setLibrary(harness.library)
        #expect(await waitUntil { harness.worker.jobs.count == 1 })
        #expect(try harness.status(id) == .running)

        await harness.queue.setRecording(true)
        #expect(await waitUntil { harness.worker.cancelled == 1 })
        await harness.queue.idle()
        #expect(try harness.status(id) == .pending)
        #expect(harness.lastState == TranscriptionQueueState(running: nil, waiting: 1, finished: 0, hold: .recording))

        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.worker.jobs.count == 1)

        await harness.queue.setRecording(false)
        await harness.queue.idle()
        #expect(harness.worker.jobs.count == 2)
        #expect(try harness.status(id) == .done)
    }

    @Test func nothingStartsWhileARecordingIsInProgress() async throws {
        let harness = try Harness()
        let id = try harness.addSession("First", at: 0)
        await harness.queue.setRecording(true)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.kick()
        #expect(harness.worker.jobs.isEmpty)
        #expect(try harness.status(id) == .pending)
        #expect(harness.lastState.hold == .recording)
        await harness.queue.setRecording(false)
        await harness.queue.idle()
        #expect(try harness.status(id) == .done)
    }

    @Test func lowPowerModeKeepsJobsFromStartingAndStopsRunningOnes() async throws {
        let harness = try Harness()
        let id = try harness.addSession("First", at: 0)
        await harness.queue.setLowPowerMode(true)
        await harness.queue.setLibrary(harness.library)
        #expect(harness.worker.jobs.isEmpty)
        #expect(harness.lastState == TranscriptionQueueState(running: nil, waiting: 1, finished: 0, hold: .lowPowerMode))

        harness.worker.script([.hang])
        await harness.queue.setLowPowerMode(false)
        #expect(await waitUntil { harness.worker.jobs.count == 1 })
        await harness.queue.setLowPowerMode(true)
        #expect(await waitUntil { harness.worker.cancelled == 1 })
        await harness.queue.idle()
        #expect(try harness.status(id) == .pending)

        await harness.queue.setLowPowerMode(false)
        await harness.queue.idle()
        #expect(try harness.status(id) == .done)
    }

    @Test func withoutAModelRecordingsStayPendingAndNothingFails() async throws {
        let harness = try Harness()
        harness.models.withLock { $0 = nil }
        let first = try harness.addSession("First", at: 0)
        let second = try harness.addSession("Second", at: 10)
        await harness.queue.setLibrary(harness.library)
        #expect(harness.worker.jobs.isEmpty)
        #expect(try harness.status(first) == .pending)
        #expect(try harness.status(second) == .pending)
        #expect(harness.lastState == TranscriptionQueueState(running: nil, waiting: 2, finished: 0, hold: .noModel))

        harness.models.withLock { $0 = SpeechModelURLs(recognition: URL(filePath: "/m"), voiceActivity: URL(filePath: "/v")) }
        await harness.queue.kick()
        await harness.queue.idle()
        #expect(try harness.status(first) == .done)
        #expect(try harness.status(second) == .done)
    }

    @Test func aMissingAudioFileFailsThatRecordingOnly() async throws {
        let harness = try Harness()
        let lost = try harness.addSession("First", at: 0)
        let kept = try harness.addSession("Second", at: 10)
        let session = try #require(try harness.store.session(id: lost))
        try FileManager.default.removeItem(at: harness.store.storage.url(forRelativePath: session.folderPath).appending(path: "audio.m4a"))
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        #expect(try harness.status(lost) == .failed)
        #expect(try harness.status(kept) == .done)
        #expect(harness.worker.jobs.count == 1)
    }

    @Test func aFailedOrCrashedWorkerFailsThatRecordingAndTheQueueGoesOn() async throws {
        let harness = try Harness()
        let reported = try harness.addSession("First", at: 0)
        let crashed = try harness.addSession("Second", at: 10)
        let fine = try harness.addSession("Third", at: 20)
        harness.worker.script([.fail, .crash])
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        #expect(try harness.status(reported) == .failed)
        #expect(try harness.status(crashed) == .failed)
        #expect(try harness.status(fine) == .done)
        #expect(try harness.store.segments(for: reported).isEmpty)
        #expect(harness.lastState == .idle)
    }

    @Test func retryQueuesAFailedTranscriptAgain() async throws {
        let harness = try Harness()
        let id = try harness.addSession("First", at: 0)
        harness.worker.script([.fail])
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        #expect(try harness.status(id) == .failed)

        await harness.queue.retry(sessionID: id)
        await harness.queue.idle()
        #expect(try harness.status(id) == .done)
        #expect(harness.worker.jobs.count == 2)
    }

    @Test func transcribeAgainKeepsTheOldSegmentsUntilTheNewOnesReplaceThem() async throws {
        let harness = try Harness()
        let id = try harness.addSession("First", at: 0)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        let before = try harness.store.segments(for: id)
        #expect(before.count == 2)

        harness.worker.script([.hang])
        await harness.queue.transcribeAgain(sessionID: id)
        #expect(await waitUntil { harness.worker.jobs.count == 2 })
        #expect(try harness.store.segments(for: id) == before)
        #expect(try harness.status(id) == .running)

        harness.worker.script([.finish])
        await harness.queue.setLibrary(nil)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        let after = try harness.store.segments(for: id)
        #expect(after.count == 2)
        #expect(after.map(\.id) != before.map(\.id))
        #expect(try harness.status(id) == .done)
    }

    @Test func aSessionLeftRunningByAQuitIsPickedUpFirst() async throws {
        let harness = try Harness()
        let interrupted = try harness.addSession("Old", at: 0)
        let later = try harness.addSession("New", at: 100)
        try harness.store.setTranscriptStatus(.running, for: interrupted)
        await harness.queue.setLibrary(harness.library)
        await harness.queue.idle()
        #expect(harness.titles(of: harness.worker.jobs) == ["Old", "New"])
        #expect(try harness.status(interrupted) == .done)
        #expect(try harness.status(later) == .done)
    }

    @Test func aLibraryChangeStopsTheJobAndWritesNothingToTheOldLibrary() async throws {
        let old = try Harness()
        let other = try Harness()
        let oldID = try old.addSession("First", at: 0)
        let newID = try other.addSession("Second", at: 0)
        // The queue and worker of `old` serve both libraries.
        old.worker.script([.hang])
        await old.queue.setLibrary(old.library)
        #expect(await waitUntil { old.worker.jobs.count == 1 })

        await old.queue.setLibrary(other.library)
        #expect(await waitUntil { old.worker.cancelled == 1 })
        await old.queue.idle()
        #expect(try old.status(oldID) == .running)
        #expect(try old.store.segments(for: oldID).isEmpty)
        #expect(old.worker.jobs.count == 2)
        #expect(try other.status(newID) == .done)
        #expect(try other.store.segments(for: newID).count == 2)
    }

    @Test func noLibraryMeansNothingToDo() async throws {
        let harness = try Harness()
        try harness.addSession("First", at: 0)
        await harness.queue.setLibrary(nil)
        await harness.queue.kick()
        #expect(harness.worker.jobs.isEmpty)
        #expect(harness.lastState == .idle)
    }
}
