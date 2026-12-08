// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// One run of speech by one side, as it is read and exported: consecutive segments of the same side, close together, are one paragraph.
public struct TranscriptParagraph: Equatable, Sendable, Identifiable {
    /// Segments of one side that start within this long of the previous one's end belong to the same paragraph.
    public static let mergeGapMs = 2_000

    /// The id of the paragraph's first segment, so the id is stable while the paragraph grows or the transcript is shown again.
    public var id: Int64
    public var track: Segment.Track
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public init(id: Int64, track: Segment.Track, startMs: Int, endMs: Int, text: String) {
        self.id = id
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }

    /// Merges segments in time order. Segments that are empty after trimming are left out.
    public static func merging(_ segments: [Segment]) -> [TranscriptParagraph] {
        var paragraphs: [TranscriptParagraph] = []
        paragraphs.reserveCapacity(segments.count)
        for segment in segments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let last = paragraphs.last, last.track == segment.track, segment.startMs - last.endMs <= mergeGapMs {
                paragraphs[paragraphs.count - 1].endMs = max(last.endMs, segment.endMs)
                paragraphs[paragraphs.count - 1].text += " " + text
            } else {
                paragraphs.append(
                    TranscriptParagraph(id: segment.id ?? Int64(paragraphs.count), track: segment.track, startMs: segment.startMs, endMs: segment.endMs, text: text))
            }
        }
        return paragraphs
    }
}

public enum ClockTime {
    /// `4:07` below one hour, `1:04:07` from one hour.
    public static func string(seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    public static func string(milliseconds: Int) -> String {
        string(seconds: TimeInterval(milliseconds) / 1000)
    }
}
