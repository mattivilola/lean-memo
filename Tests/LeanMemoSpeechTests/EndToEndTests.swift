// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
import LeanMemoWhisper
import Testing
@testable import LeanMemoSpeech

/// These tests load the real speech model, so they run only when both variables are set:
/// `LEANMEMO_SPEECH_MODELS` (a directory with `ggml-large-v3-turbo-q8_0.bin` and `ggml-silero-v5.1.2.bin`) and
/// `LEANMEMO_SPEECH_DATA` (a directory with `sanity/clip1|clip2.m4a|.ref.txt` and `sanity-long/long.m4a|.ref.txt`,
/// Finnish speech). `LEANMEMO_WORKER` can point the worker test at another build of `LeanMemoWorker`.
private enum Environment {
    static let models = ProcessInfo.processInfo.environment["LEANMEMO_SPEECH_MODELS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static let data = ProcessInfo.processInfo.environment["LEANMEMO_SPEECH_DATA"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static var enabled: Bool { models != nil && data != nil }
}

private struct Clip {
    var samples: [Float]
    var sampleRate: Double
    var reference: String

    init(_ name: String, in folder: String) throws {
        guard let data = Environment.data else { throw CocoaError(.fileNoSuchFile) }
        let url = data.appending(path: "\(folder)/\(name).m4a")
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw CocoaError(.fileReadUnknown)
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadUnknown) }
        samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        sampleRate = file.processingFormat.sampleRate
        reference = try String(contentsOf: data.appending(path: "\(folder)/\(name).ref.txt"), encoding: .utf8)
    }

    var seconds: Double { Double(samples.count) / sampleRate }
}

@Suite(.enabled(if: Environment.enabled), .serialized, .timeLimit(.minutes(60))) struct EndToEndTests {
    private func makeTranscriber() throws -> WhisperTranscriber {
        let models = try #require(Environment.models)
        return WhisperTranscriber(
            modelURL: models.appending(path: "ggml-large-v3-turbo-q8_0.bin"), vadModelURL: models.appending(path: "ggml-silero-v5.1.2.bin")
        )
    }

    private func text(_ segments: [TranscriptSegment], _ track: TranscriptTrack) -> String {
        segments.filter { $0.track == track }.map(\.text).joined(separator: " ")
    }

    private func decibels(_ gain: Float) -> Float { pow(10, gain / 20) }

    @Test func eachTrackGetsItsOwnSpeech() async throws {
        let clip1 = try Clip("clip1", in: "sanity")
        let clip2 = try Clip("clip2", in: "sanity")
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "session.wav")
            try writeAudio([clip1.samples, clip2.samples], to: url, sampleRate: clip1.sampleRate)
            let result = try await TranscriptionPipeline(transcriber: makeTranscriber())
                .run(file: url, language: .auto, prompt: nil) { _ in }
            let microphone = text(result.segments, .microphone)
            let system = text(result.segments, .system)
            print("clip1 on the microphone track: WER \(TextMetrics.wordErrorRate(reference: clip1.reference, hypothesis: microphone))")
            print("clip2 on the system track: WER \(TextMetrics.wordErrorRate(reference: clip2.reference, hypothesis: system))")
            #expect(TextMetrics.wordErrorRate(reference: clip1.reference, hypothesis: microphone) < 0.3)
            #expect(TextMetrics.wordErrorRate(reference: clip2.reference, hypothesis: system) < 0.3)
            #expect(result.language == "fi")
            #expect(result.model == "large-v3-turbo-q8_0")
            #expect(abs(result.audioDurationMs - Int(max(clip1.seconds, clip2.seconds) * 1000)) < 50)
            #expect(result.segments.allSatisfy { $0.startMs >= 0 && $0.startMs < $0.endMs && $0.endMs <= result.audioDurationMs + 500 })
            let microphoneEnd = try #require(result.segments.last { $0.track == .microphone }?.endMs)
            let systemEnd = try #require(result.segments.last { $0.track == .system }?.endMs)
            #expect(abs(Double(microphoneEnd) / 1000 - clip1.seconds) < 2)
            #expect(abs(Double(systemEnd) / 1000 - clip2.seconds) < 2)
            #expect(result.segments.map(\.startMs) == result.segments.map(\.startMs).sorted())
        }
    }

    @Test func echoOfTheCallOnTheMicrophoneIsRemoved() async throws {
        let clip1 = try Clip("clip1", in: "sanity")
        let clip2 = try Clip("clip2", in: "sanity")
        try await withTemporaryDirectory { directory in
            let rate = clip1.sampleRate
            let delay = Int(0.046 * rate)
            let gain = decibels(-22)
            let secondStart = clip1.samples.count + Int(rate)
            var microphone = [Float](repeating: 0, count: secondStart + clip2.samples.count)
            for (index, sample) in clip1.samples.enumerated() { microphone[index + delay] += gain * sample }
            for (index, sample) in clip2.samples.enumerated() { microphone[secondStart + index] += sample }
            let url = directory.appending(path: "echo.wav")
            try writeAudio([microphone, clip1.samples], to: url, sampleRate: rate)
            let result = try await TranscriptionPipeline(transcriber: makeTranscriber())
                .run(file: url, language: .auto, prompt: nil) { _ in }
            let microphoneText = text(result.segments, .microphone)
            print("echo case: microphone WER against clip2 \(TextMetrics.wordErrorRate(reference: clip2.reference, hypothesis: microphoneText))")
            #expect(TextMetrics.wordErrorRate(reference: clip2.reference, hypothesis: microphoneText) < 0.3)
            #expect(result.segments.filter { $0.track == .microphone }.allSatisfy { Double($0.startMs) / 1000 >= clip1.seconds })
            #expect(TextMetrics.wordErrorRate(reference: clip1.reference, hypothesis: text(result.segments, .system)) < 0.3)
        }
    }

    @Test func silentSessionYieldsNothingQuickly() async throws {
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "silent.wav")
            let silence = [Float](repeating: 0, count: 60 * 16_000)
            try writeAudio([silence, silence], to: url, sampleRate: 16_000)
            let transcriber = try makeTranscriber()
            try await transcriber.prepare()
            let start = ContinuousClock.now
            let result = try await TranscriptionPipeline(transcriber: transcriber).run(file: url, language: .auto, prompt: nil) { _ in }
            let elapsed = ContinuousClock.now - start
            print("silent 60 s stereo file: \(elapsed)")
            #expect(result.segments.isEmpty)
            #expect(result.language == nil)
            #expect(elapsed < .seconds(1))
        }
    }

    @Test func fifteenMinutesThroughTheWorkerProcess() async throws {
        let long = try Clip("long", in: "sanity-long")
        let worker = try workerExecutable()
        let models = try #require(Environment.models)
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "long-stereo.wav")
            try writeAudio([long.samples, long.samples], to: url, sampleRate: long.sampleRate)
            let job = WorkerJob(
                audioPath: url.path, modelPath: models.appending(path: "ggml-large-v3-turbo-q8_0.bin").path,
                vadModelPath: models.appending(path: "ggml-silero-v5.1.2.bin").path, language: .fixed("fi"), prompt: nil
            )
            var fractions: [Double] = []
            var finished: (segments: [TranscriptSegment], audioDurationMs: Int, elapsedMs: Int)?
            let wallStart = ContinuousClock.now
            for try await event in WorkerClient().run(job, executable: worker) {
                switch event {
                case .progress(let fraction): fractions.append(fraction)
                case .finished(let segments, _, _, let audioDurationMs, let elapsedMs): finished = (segments, audioDurationMs, elapsedMs)
                case .failed(let message): Issue.record("the worker failed: \(message)")
                }
            }
            let wall = ContinuousClock.now - wallStart
            let result = try #require(finished)
            let hypothesis = TextMetrics.normalizedWords(text(result.segments, .system))
            let alignment = TextMetrics.align(reference: TextMetrics.normalizedWords(long.reference), hypothesis: hypothesis)
            let audioSeconds = Double(result.audioDurationMs) / 1000
            print("""
                worker run: \(audioSeconds) s of audio, two channels, \(Double(result.elapsedMs) / 1000) s transcribing, \(wall) wall
                audio seconds per wall second: \(audioSeconds / (Double(result.elapsedMs) / 1000)) per file, \
                \(2 * audioSeconds / (Double(result.elapsedMs) / 1000)) per channel
                WER \(alignment.wordErrorRate) (S \(alignment.substitutions) D \(alignment.deletions) I \(alignment.insertions) of \(alignment.referenceCount))
                longest run of missing words \(alignment.longestDeletionRun), of extra words \(alignment.longestInsertionRun)
                microphone segments kept after echo removal: \(result.segments.filter { $0.track == .microphone }.count)
                """)
            #expect(fractions == fractions.sorted())
            #expect(fractions.last == 1)
            #expect(alignment.wordErrorRate < 0.25)
            #expect(alignment.longestDeletionRun < 8)
            #expect(alignment.longestInsertionRun < 8)
            #expect(result.segments.map(\.startMs) == result.segments.map(\.startMs).sorted())
        }
    }

    private func workerExecutable() throws -> URL {
        if let path = ProcessInfo.processInfo.environment["LEANMEMO_WORKER"] { return URL(fileURLWithPath: path) }
        return Bundle(for: TestBundleAnchor.self).bundleURL.deletingLastPathComponent().appending(path: "LeanMemoWorker")
    }
}

/// A class in the test bundle, so that the bundle and the build products beside it can be found.
private final class TestBundleAnchor {}
