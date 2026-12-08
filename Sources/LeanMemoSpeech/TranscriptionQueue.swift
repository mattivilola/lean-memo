// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// A recording that waits for its transcript: the session and where its audio is.
public struct TranscriptionWork: Sendable, Equatable {
    public var sessionID: Int64
    public var audioURL: URL

    public init(sessionID: Int64, audioURL: URL) {
        self.sessionID = sessionID
        self.audioURL = audioURL
    }
}

/// What the queue reads from and writes to one library. Every call is for the library it was made for, so a job that
/// outlives a library change can never write into another one.
public struct TranscriptionLibrary: Sendable {
    /// Sessions whose transcript is queued or was interrupted by a quit, oldest first.
    public var awaiting: @Sendable () throws -> [TranscriptionWork]
    public var setStatus: @Sendable (_ sessionID: Int64, _ status: Session.TranscriptStatus) throws -> Void
    public var save: @Sendable (_ sessionID: Int64, _ segments: [Segment], _ language: String?, _ model: String) throws -> Void

    public init(
        awaiting: @escaping @Sendable () throws -> [TranscriptionWork],
        setStatus: @escaping @Sendable (Int64, Session.TranscriptStatus) throws -> Void,
        save: @escaping @Sendable (Int64, [Segment], String?, String) throws -> Void
    ) {
        self.awaiting = awaiting
        self.setStatus = setStatus
        self.save = save
    }
}

extension TranscriptionLibrary {
    /// The library behind `store`: its sessions' audio files and transcripts.
    public init(store: SessionStore) {
        self.init(
            awaiting: {
                try store.sessionsAwaitingTranscription().compactMap { session in
                    guard let id = session.id, let audioFile = session.audioFile else { return nil }
                    let folder = store.storage.url(forRelativePath: session.folderPath)
                    return TranscriptionWork(sessionID: id, audioURL: folder.appending(path: audioFile))
                }
            },
            // Queueing goes through the store's own rule, so a session without audio never waits for a transcript.
            setStatus: { id, status in
                if status == .pending { try store.requestTranscription(for: id) } else { try store.setTranscriptStatus(status, for: id) }
            },
            save: { try store.saveTranscript(for: $0, segments: $1, language: $2, model: $3) })
    }
}

/// What the queue shows: the job that runs, how many wait, and why nothing runs when something waits.
public struct TranscriptionQueueState: Sendable, Equatable {
    public struct Running: Sendable, Equatable {
        public var sessionID: Int64
        /// 0 to 1.
        public var fraction: Double
    }

    /// Why queued work does not run.
    public enum Hold: Sendable, Equatable {
        case noModel, recording, lowPowerMode
    }

    public var running: Running?
    /// Recordings queued behind the running one, or all of them when nothing runs.
    public var waiting = 0
    /// Recordings that were finished or failed since the queue last had nothing to do.
    public var finished = 0
    public var hold: Hold?

    public static let idle = TranscriptionQueueState()
}

/// Turns finished recordings into transcripts, one at a time, oldest first. Recording has priority: while one is in
/// progress, or the Mac is in Low Power Mode, nothing starts and a running job is stopped and queued again.
public actor TranscriptionQueue {
    public struct Options: Sendable, Equatable {
        public var language: LanguageChoice
        public var prompt: String?

        public init(language: LanguageChoice, prompt: String?) {
            self.language = language
            self.prompt = prompt
        }
    }

    public typealias Worker = @Sendable (WorkerJob) -> AsyncThrowingStream<WorkerEvent, any Error>

    private struct Job {
        var sessionID: Int64
        var generation: Int
        var task: Task<Void, Never>
    }

    private let models: @Sendable () -> SpeechModelURLs?
    private let options: @Sendable () -> Options
    private let worker: Worker
    private let publish: @Sendable (TranscriptionQueueState) -> Void

    private var library: TranscriptionLibrary?
    /// Changes with the library, so a job that outlives a library change is recognised and its result dropped.
    private var generation = 0
    private var isRecording = false
    private var isLowPowerMode = false
    private var job: Job?
    private var fraction = 0.0
    /// True once the running job was cancelled to make way for a recording; it is queued again when it ends.
    private var isPausing = false
    private var finished = 0
    private var state = TranscriptionQueueState.idle

    /// `models` is nil until the speech model is installed. `options` is read when a job starts. `worker` runs a job;
    /// the app passes `WorkerClient`. `publish` receives every change of the state, in order.
    public init(
        models: @escaping @Sendable () -> SpeechModelURLs?,
        options: @escaping @Sendable () -> Options,
        worker: @escaping Worker,
        publish: @escaping @Sendable (TranscriptionQueueState) -> Void
    ) {
        self.models = models
        self.options = options
        self.worker = worker
        self.publish = publish
    }

    // MARK: Inputs

    /// Looks for work. Call it at launch, when a recording ends, when the model is installed and whenever the queue may
    /// have something to do.
    public func kick() {
        guard let library else { return setState(.idle) }
        if let job, job.generation != generation { return }
        do {
            var work = try library.awaiting()
            if job == nil {
                while let next = work.first, holdReason == nil {
                    guard FileManager.default.fileExists(atPath: next.audioURL.path) else {
                        SpeechLog.queue.error("a recording has no audio file; its transcript failed")
                        try library.setStatus(next.sessionID, .failed)
                        finished += 1
                        work.removeFirst()
                        continue
                    }
                    try start(next, in: library)
                    break
                }
            }
            if work.isEmpty { finished = 0 }
            setState(snapshot(queued: work.count))
        } catch {
            SpeechLog.queue.error("the transcription queue could not use the library: \(String(describing: error), privacy: .public)")
        }
    }

    /// Switches to another library, or to none. A running job is stopped without touching either library.
    public func setLibrary(_ library: TranscriptionLibrary?) {
        generation += 1
        self.library = library
        finished = 0
        job?.task.cancel()
        kick()
    }

    public func setRecording(_ isRecording: Bool) {
        self.isRecording = isRecording
        pauseIfNeeded()
        kick()
    }

    public func setLowPowerMode(_ isLowPowerMode: Bool) {
        self.isLowPowerMode = isLowPowerMode
        pauseIfNeeded()
        kick()
    }

    /// Queues the transcript of a session whose transcript failed.
    public func retry(sessionID: Int64) {
        requeue(sessionID)
    }

    /// Queues another transcript of a finished session, for example after the language changed. The old segments stay
    /// until the new ones replace them.
    public func transcribeAgain(sessionID: Int64) {
        requeue(sessionID)
    }

    /// Resolves when nothing runs. Work that cannot start, for example without a model, does not hold it back.
    public func idle() async {
        while let task = job?.task {
            await task.value
        }
    }

    // MARK: Jobs

    private var holdReason: TranscriptionQueueState.Hold? {
        if models() == nil { return .noModel }
        if isRecording { return .recording }
        if isLowPowerMode { return .lowPowerMode }
        return nil
    }

    private func requeue(_ sessionID: Int64) {
        guard let library else { return }
        do {
            try library.setStatus(sessionID, .pending)
        } catch {
            SpeechLog.queue.error("could not queue a transcript: \(String(describing: error), privacy: .public)")
        }
        kick()
    }

    /// Stops the running job when a recording or Low Power Mode asks for the Mac.
    private func pauseIfNeeded() {
        guard let job, job.generation == generation, !isPausing, isRecording || isLowPowerMode else { return }
        isPausing = true
        job.task.cancel()
    }

    private func start(_ work: TranscriptionWork, in library: TranscriptionLibrary) throws {
        guard let modelURLs = models() else { return }
        try library.setStatus(work.sessionID, .running)
        let options = options()
        let request = WorkerJob(
            audioPath: work.audioURL.path, modelPath: modelURLs.recognition.path, vadModelPath: modelURLs.voiceActivity.path,
            language: options.language, prompt: options.prompt)
        let generation = generation
        let sessionID = work.sessionID
        fraction = 0
        isPausing = false
        job = Job(
            sessionID: sessionID, generation: generation,
            task: Task { await self.run(request, sessionID: sessionID, in: library, generation: generation) })
    }

    private func run(_ request: WorkerJob, sessionID: Int64, in library: TranscriptionLibrary, generation: Int) async {
        var isDone = false
        do {
            for try await event in worker(request) {
                switch event {
                case .progress(let fraction):
                    progress(fraction, generation: generation)
                case .finished(let segments, let language, let model, _, _):
                    guard generation == self.generation, !Task.isCancelled else { break }
                    let stored = segments.map {
                        Segment(sessionID: sessionID, track: $0.track, startMs: $0.startMs, endMs: $0.endMs, text: $0.text, language: $0.language)
                    }
                    try library.save(sessionID, stored, language, model)
                    isDone = true
                case .failed:
                    SpeechLog.queue.error("a transcription failed")
                }
            }
        } catch {
            SpeechLog.queue.error("a transcription failed: \(String(describing: error), privacy: .public)")
        }
        ended(sessionID: sessionID, isDone: isDone, in: library, generation: generation)
    }

    private func progress(_ fraction: Double, generation: Int) {
        guard generation == self.generation, job != nil else { return }
        let rounded = (min(max(fraction, 0), 1) * 100).rounded() / 100
        guard rounded != self.fraction else { return }
        self.fraction = rounded
        setState(snapshot(queued: state.waiting + 1))
    }

    private func ended(sessionID: Int64, isDone: Bool, in library: TranscriptionLibrary, generation: Int) {
        let wasPaused = isPausing
        job = nil
        isPausing = false
        // After a library change the old library is left as it is: a job that was running there is picked up again
        // when that library is opened.
        if generation == self.generation, !isDone {
            do {
                try library.setStatus(sessionID, wasPaused ? .pending : .failed)
            } catch {
                SpeechLog.queue.error("could not record a transcript outcome: \(String(describing: error), privacy: .public)")
            }
        }
        if generation == self.generation, isDone || !wasPaused { finished += 1 }
        kick()
    }

    // MARK: State

    /// `queued` counts the sessions that await a transcript, the running one included.
    private func snapshot(queued: Int) -> TranscriptionQueueState {
        let running = job.map { TranscriptionQueueState.Running(sessionID: $0.sessionID, fraction: fraction) }
        let waiting = running == nil ? queued : max(queued - 1, 0)
        return TranscriptionQueueState(running: running, waiting: waiting, finished: finished, hold: waiting > 0 ? holdReason : nil)
    }

    private func setState(_ next: TranscriptionQueueState) {
        guard next != state else { return }
        state = next
        publish(next)
    }
}
