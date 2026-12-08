// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct TranscriptionResult: Sendable, Equatable {
    public var segments: [TranscriptSegment]
    /// The language with the most speech, by total segment duration.
    public var language: String?
    public var model: String
    public var audioDurationMs: Int
}

/// Turns a session recording into a merged, timed transcript: each channel in windows of at most five minutes,
/// the microphone first, then the system audio.
public struct TranscriptionPipeline: Sendable {
    private let transcriber: any Transcriber
    private let planner: WindowPlanner

    public init(transcriber: any Transcriber, planner: WindowPlanner = WindowPlanner()) {
        self.transcriber = transcriber
        self.planner = planner
    }

    /// - Parameters:
    ///   - prompt: Names and terms to spell correctly; passed to every window as the engine's initial prompt.
    ///   - progress: Called with a fraction from 0 to 1 by audio processed across both channels, never decreasing.
    public func run(
        file: URL,
        language: LanguageChoice,
        prompt: String?,
        progress: @Sendable (Double) -> Void
    ) async throws -> TranscriptionResult {
        let reader = try SessionAudioReader(url: file)
        try await transcriber.prepare()
        let totalSamples = Double(reader.tracks.count) * reader.duration * Double(SessionAudioReader.sampleRate)
        var processedSamples = 0
        var lastFraction = 0.0
        func report(adding samples: Int) {
            processedSamples += samples
            lastFraction = max(lastFraction, min(Double(processedSamples) / totalSamples, 1))
            progress(lastFraction)
        }
        progress(0)

        var segments: [TranscriptSegment] = []
        for track in reader.tracks {
            try await transcribe(
                track, of: reader, language: language, prompt: prompt, into: &segments, onWindow: { report(adding: $0) }
            )
        }
        progress(1)
        return TranscriptionResult(
            segments: TranscriptMerger.merge(segments),
            language: Self.dominantLanguage(of: segments),
            model: transcriber.modelName,
            audioDurationMs: Int((reader.duration * 1000).rounded())
        )
    }

    private func transcribe(
        _ track: TranscriptTrack,
        of audio: SessionAudioReader,
        language: LanguageChoice,
        prompt: String?,
        into segments: inout [TranscriptSegment],
        onWindow: (Int) -> Void
    ) async throws {
        let channel = try audio.channelReader(for: track)
        var buffer: [Float] = []
        var windowStart = 0
        var endOfInput = false
        while !endOfInput || !buffer.isEmpty {
            try Task.checkCancellation()
            while !endOfInput, buffer.count < planner.maxWindowSamples {
                if let piece = try channel.nextPiece() { buffer += piece } else { endOfInput = true }
            }
            let length = planner.windowLength(in: buffer, endOfInput: endOfInput)
            let window = buffer[..<length]
            if !planner.isSilent(window) {
                let result = try await transcriber.transcribe(samples16k: Array(window), language: language, prompt: prompt)
                let offsetMs = windowStart * 1000 / SessionAudioReader.sampleRate
                segments += result.segments.map {
                    TranscriptSegment(
                        track: track, startMs: $0.startMs + offsetMs, endMs: $0.endMs + offsetMs, text: $0.text, language: result.language
                    )
                }
            }
            buffer.removeFirst(length)
            windowStart += length
            onWindow(length)
        }
    }

    private static func dominantLanguage(of segments: [TranscriptSegment]) -> String? {
        var speech: [String: Int] = [:]
        for segment in segments {
            guard let language = segment.language else { continue }
            speech[language, default: 0] += max(segment.endMs - segment.startMs, 0)
        }
        return speech.max { lhs, rhs in lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key }?.key
    }
}
