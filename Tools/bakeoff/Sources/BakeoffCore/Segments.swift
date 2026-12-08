// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A transcribed span of audio.
public struct Segment: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Language hint passed to an engine.
public enum LanguageHint: String, Codable, CaseIterable, Sendable {
    case finnish = "fi"
    case english = "en"
    case auto
}

public enum Silence {
    public static let sampleRate = 16_000
    /// Analysis frame length in seconds.
    public static let frameSeconds = 0.02
    /// A frame is silent when its RMS is below this value (about -50 dBFS).
    public static let rmsThreshold: Float = 0.003
    /// Minimum length of a silent span in seconds.
    public static let minimumSeconds = 2.0

    /// Spans of the audio that stay below the energy threshold for at least `minimumSeconds`.
    public static func silentSpans(
        samples: [Float],
        sampleRate: Int = Silence.sampleRate,
        frameSeconds: Double = Silence.frameSeconds,
        rmsThreshold: Float = Silence.rmsThreshold,
        minimumSeconds: Double = Silence.minimumSeconds
    ) -> [ClosedRange<Double>] {
        let frameLength = max(1, Int(Double(sampleRate) * frameSeconds))
        var spans: [ClosedRange<Double>] = []
        var spanStart: Int?
        var frameIndex = 0
        var offset = 0
        func close(at endFrame: Int) {
            guard let first = spanStart else { return }
            let start = Double(first * frameLength) / Double(sampleRate)
            let end = min(Double(endFrame * frameLength), Double(samples.count)) / Double(sampleRate)
            if end - start >= minimumSeconds { spans.append(start...end) }
            spanStart = nil
        }
        while offset < samples.count {
            let end = min(offset + frameLength, samples.count)
            var energy: Float = 0
            for index in offset..<end { energy += samples[index] * samples[index] }
            let rms = (energy / Float(end - offset)).squareRoot()
            if rms < rmsThreshold {
                if spanStart == nil { spanStart = frameIndex }
            } else {
                close(at: frameIndex)
            }
            frameIndex += 1
            offset = end
        }
        close(at: frameIndex)
        return spans
    }

    /// Number of hypothesis words in segments that lie entirely inside one silent span.
    public static func wordsInSilence(segments: [Segment], spans: [ClosedRange<Double>]) -> Int {
        segments
            .filter { segment in spans.contains { $0.contains(segment.start) && $0.contains(segment.end) } }
            .reduce(0) { $0 + TextNormalizer.words($1.text).count }
    }

    /// Whether segments have non-decreasing starts, `0 <= start <= end` and
    /// `end <= duration + tolerance`. An empty list is not usable.
    public static func timestampsUsable(segments: [Segment], duration: Double, tolerance: Double = 0.5) -> Bool {
        guard !segments.isEmpty else { return false }
        var previousStart = 0.0
        for segment in segments {
            guard segment.start >= previousStart, segment.end >= segment.start, segment.end <= duration + tolerance
            else { return false }
            previousStart = segment.start
        }
        return true
    }
}
