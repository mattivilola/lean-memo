// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization
import Testing
@testable import LeanMemoSpeech

/// Answers one segment per window and says which channel it heard by the window's loudness:
/// peak above 0.4 is the microphone (`left`, language fi), the rest the system audio (`right`, language en).
private actor FakeTranscriber: Transcriber {
    struct Call: Equatable {
        var sampleCount: Int
        var language: LanguageChoice
        var prompt: String?
        var heard: String
    }

    nonisolated let modelName = "fake-model"
    private(set) var calls: [Call] = []
    private(set) var prepared = 0
    private let cancelOnCall: Int?

    init(cancelOnCall: Int? = nil) { self.cancelOnCall = cancelOnCall }

    func prepare() { prepared += 1 }

    func transcribe(samples16k: [Float], language: LanguageChoice, prompt: String?) -> Transcription {
        let isMicrophone = peak(samples16k) > 0.4
        calls.append(Call(sampleCount: samples16k.count, language: language, prompt: prompt, heard: isMicrophone ? "left" : "right"))
        if calls.count == cancelOnCall { withUnsafeCurrentTask { $0?.cancel() } }
        let length = isMicrophone ? 800 : 200
        return Transcription(
            segments: [TimedText(startMs: 100, endMs: 100 + length, text: "\(isMicrophone ? "left" : "right") \(calls.count)")],
            language: isMicrophone ? "fi" : "en"
        )
    }
}

private final class ProgressRecorder: Sendable {
    private let recorded = Mutex<[Double]>([])
    func record(_ fraction: Double) { recorded.withLock { $0.append(fraction) } }
    var fractions: [Double] { recorded.withLock { $0 } }
}

@Suite struct TranscriptionPipelineTests {
    /// Windows of at most 3 s, searching the last second in frames of 100 ms.
    private let planner = WindowPlanner(maxWindowSamples: 48_000, searchSamples: 16_000, frameSamples: 1_600)

    private func makeSession(in directory: URL, seconds: Double = 7, left: Float = 0.5, right: Float = 0.25) throws -> URL {
        let url = directory.appending(path: "session.wav")
        try writeAudio(
            [
                tone(frequency: 300, amplitude: left, seconds: seconds, sampleRate: 16_000),
                tone(frequency: 700, amplitude: right, seconds: seconds, sampleRate: 16_000)
            ],
            to: url, sampleRate: 16_000
        )
        return url
    }

    @Test func runsMicrophoneThenSystemAndOffsetsEachWindow() async throws {
        try await withTemporaryDirectory { directory in
            let transcriber = FakeTranscriber()
            let pipeline = TranscriptionPipeline(transcriber: transcriber, planner: planner)
            let result = try await pipeline.run(file: makeSession(in: directory), language: .fixed("fi"), prompt: "Mikko, Nokia") { _ in }
            let calls = await transcriber.calls
            let microphoneCalls = calls.filter { $0.heard == "left" }
            let systemCalls = calls.filter { $0.heard == "right" }
            #expect(calls.map(\.heard) == microphoneCalls.map(\.heard) + systemCalls.map(\.heard))
            #expect(microphoneCalls.count >= 3)
            #expect(microphoneCalls.map(\.sampleCount).allSatisfy { $0 <= 48_000 })
            #expect(abs(microphoneCalls.map(\.sampleCount).reduce(0, +) - 112_000) < 400)
            #expect(calls.allSatisfy { $0.prompt == "Mikko, Nokia" && $0.language == .fixed("fi") })
            #expect(await transcriber.prepared == 1)

            var windowStarts: [Int] = []
            var consumed = 0
            for count in microphoneCalls.map(\.sampleCount) {
                windowStarts.append(consumed)
                consumed += count
            }
            let microphone = result.segments.filter { $0.track == .microphone }
            #expect(microphone.map(\.startMs) == windowStarts.map { $0 / 16 + 100 })
            #expect(microphone.map(\.endMs) == windowStarts.map { $0 / 16 + 900 })
            #expect(result.segments.filter { $0.track == .system }.count == systemCalls.count)
            #expect(result.segments.map(\.startMs) == result.segments.map(\.startMs).sorted())
            #expect(result.model == "fake-model")
            #expect(abs(result.audioDurationMs - 7_000) < 5)
        }
    }

    @Test func silentChannelIsNeverTranscribed() async throws {
        try await withTemporaryDirectory { directory in
            let transcriber = FakeTranscriber()
            let progress = ProgressRecorder()
            let pipeline = TranscriptionPipeline(transcriber: transcriber, planner: planner)
            let url = try makeSession(in: directory, right: 0)
            let result = try await pipeline.run(file: url, language: .auto, prompt: nil) { progress.record($0) }
            #expect(await transcriber.calls.allSatisfy { $0.heard == "left" })
            #expect(result.segments.allSatisfy { $0.track == .microphone })
            #expect(progress.fractions.last == 1)
        }
    }

    @Test func fullySilentFileProducesNothingAndNoCalls() async throws {
        try await withTemporaryDirectory { directory in
            let transcriber = FakeTranscriber()
            let url = try makeSession(in: directory, left: 0, right: 0.0004)
            let result = try await TranscriptionPipeline(transcriber: transcriber, planner: planner)
                .run(file: url, language: .auto, prompt: nil) { _ in }
            #expect(result.segments.isEmpty)
            #expect(result.language == nil)
            #expect(await transcriber.calls.isEmpty)
        }
    }

    @Test func progressIsMonotonicAndEndsAtOne() async throws {
        try await withTemporaryDirectory { directory in
            let progress = ProgressRecorder()
            let pipeline = TranscriptionPipeline(transcriber: FakeTranscriber(), planner: planner)
            _ = try await pipeline.run(file: makeSession(in: directory), language: .auto, prompt: nil) { progress.record($0) }
            let values = progress.fractions
            #expect(values.first == 0)
            #expect(values.last == 1)
            #expect(values == values.sorted())
            #expect(values.allSatisfy { (0...1).contains($0) })
            #expect(values.count >= 6)
            // The microphone is half of the audio, so the fraction is about one half when it is done.
            #expect(values.contains { abs($0 - 0.5) < 0.02 })
        }
    }

    @Test func monoFileProgressCoversOneChannel() async throws {
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "mono.wav")
            try writeAudio([tone(frequency: 300, amplitude: 0.5, seconds: 4, sampleRate: 16_000)], to: url, sampleRate: 16_000)
            let progress = ProgressRecorder()
            let transcriber = FakeTranscriber()
            let result = try await TranscriptionPipeline(transcriber: transcriber, planner: planner)
                .run(file: url, language: .auto, prompt: nil) { progress.record($0) }
            #expect(result.segments.allSatisfy { $0.track == .microphone })
            #expect(progress.fractions.last == 1)
            #expect(progress.fractions.first == 0)
            #expect(progress.fractions.count >= 3)
        }
    }

    @Test func dominantLanguageIsBySpeechDuration() async throws {
        try await withTemporaryDirectory { directory in
            let pipeline = TranscriptionPipeline(transcriber: FakeTranscriber(), planner: planner)
            let result = try await pipeline.run(file: makeSession(in: directory), language: .auto, prompt: nil) { _ in }
            // The microphone windows say fi for 800 ms each, the system windows en for 200 ms each.
            #expect(result.language == "fi")
            #expect(Set(result.segments.compactMap(\.language)) == ["fi", "en"])
        }
    }

    @Test func cancellationStopsBetweenWindows() async throws {
        try await withTemporaryDirectory { directory in
            let transcriber = FakeTranscriber(cancelOnCall: 1)
            let pipeline = TranscriptionPipeline(transcriber: transcriber, planner: planner)
            let url = try makeSession(in: directory)
            let run = Task { try await pipeline.run(file: url, language: .auto, prompt: nil) { _ in } }
            await #expect(throws: CancellationError.self) { try await run.value }
            #expect(await transcriber.calls.count == 1)
        }
    }

    @Test func unreadableFileFailsBeforeTheEngineIsTouched() async throws {
        let transcriber = FakeTranscriber()
        let missing = URL(fileURLWithPath: "/nonexistent/session.m4a")
        await #expect(throws: SessionAudioError.unreadableFile(path: missing.path)) {
            try await TranscriptionPipeline(transcriber: transcriber).run(file: missing, language: .auto, prompt: nil) { _ in }
        }
        #expect(await transcriber.prepared == 0)
    }
}
