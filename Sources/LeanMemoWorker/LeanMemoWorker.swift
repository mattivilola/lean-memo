// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoSpeech
import LeanMemoWhisper

/// Transcribes one session recording. The job arrives as JSON on stdin (or from the file named by `--job`);
/// events leave as one JSON object per line on stdout. Exits 0 after `finished` and 1 after `failed`.
@main
struct LeanMemoWorker {
    /// Held for the life of the process so that SIGTERM stops the worker at once, even in the middle of a model run.
    private static let termination: any DispatchSourceSignal = {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .utility))
        source.setEventHandler { _exit(128 + SIGTERM) }
        source.resume()
        return source
    }()

    static func main() async {
        _ = termination
        do {
            let job = try readJob(arguments: CommandLine.arguments)
            let finished = try await run(job)
            try emit(finished)
            exit(0)
        } catch {
            SpeechLog.worker.error("the transcription failed")
            try? emit(.failed(message: String(describing: error)))
            exit(1)
        }
    }

    private static func readJob(arguments: [String]) throws -> WorkerJob {
        let data: Data
        if let flag = arguments.firstIndex(of: "--job"), arguments.indices.contains(flag + 1) {
            data = try Data(contentsOf: URL(fileURLWithPath: arguments[flag + 1]))
        } else {
            data = try FileHandle.standardInput.readToEnd() ?? Data()
        }
        return try WorkerCodec.decode(WorkerJob.self, from: data)
    }

    private static func run(_ job: WorkerJob) async throws -> WorkerEvent {
        let start = ContinuousClock.now
        let transcriber = WhisperTranscriber(modelURL: URL(fileURLWithPath: job.modelPath), vadModelURL: URL(fileURLWithPath: job.vadModelPath))
        let result = try await TranscriptionPipeline(transcriber: transcriber).run(
            file: URL(fileURLWithPath: job.audioPath), language: job.language, prompt: job.prompt
        ) { fraction in try? emit(.progress(fraction: fraction)) }
        let elapsed = ContinuousClock.now - start
        return .finished(
            segments: result.segments, language: result.language, model: result.model, audioDurationMs: result.audioDurationMs,
            elapsedMs: Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        )
    }

    private static func emit(_ event: WorkerEvent) throws {
        try FileHandle.standardOutput.write(contentsOf: WorkerCodec.line(event))
    }
}
