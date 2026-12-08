// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Cleans the segments of both tracks, removes the microphone's echo of the call and sorts the result.
public enum TranscriptMerger {
    /// How far apart in time a microphone segment and a system segment can be and still count as overlapping.
    static let overlapToleranceMs = 1_500
    /// Share of a microphone segment's words that must also occur in the overlapping system speech.
    static let echoContainment = 0.7
    /// Segments up to this many words are echo only when every word is contained.
    static let shortSegmentWords = 2

    public static func merge(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        let speech = segments.compactMap(trimmed).filter { !isNonSpeechTag($0.text) }
        let system = speech.filter { $0.track == .system }
        let systemWords = system.map { words(in: $0.text) }
        let kept = speech.filter { segment in
            segment.track == .system || !isEcho(segment, of: system, systemWords: systemWords)
        }
        return kept.enumerated().sorted { lhs, rhs in
            if lhs.element.startMs != rhs.element.startMs { return lhs.element.startMs < rhs.element.startMs }
            if lhs.element.track != rhs.element.track { return lhs.element.track == .system }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func trimmed(_ segment: TranscriptSegment) -> TranscriptSegment? {
        var segment = segment
        segment.text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return segment.text.isEmpty ? nil : segment
    }

    /// Whisper marks sounds with a bracketed tag, such as `[BLANK_AUDIO]`, `[Music]` or `(music)`.
    private static func isNonSpeechTag(_ text: String) -> Bool {
        var rest = Substring(text)
        while let first = rest.first, let closing = closingBracket(for: first) {
            guard let end = rest.firstIndex(of: closing) else { return false }
            rest = rest[rest.index(after: end)...].drop { $0.isWhitespace }
        }
        return rest.isEmpty
    }

    private static func closingBracket(for opening: Character) -> Character? {
        switch opening {
        case "[": "]"
        case "(": ")"
        default: nil
        }
    }

    private static func isEcho(_ segment: TranscriptSegment, of system: [TranscriptSegment], systemWords: [[String]]) -> Bool {
        let micWords = words(in: segment.text)
        guard !micWords.isEmpty else { return false }
        var available: [String: Int] = [:]
        for (candidate, candidateWords) in zip(system, systemWords)
        where candidate.startMs - overlapToleranceMs < segment.endMs && candidate.endMs + overlapToleranceMs > segment.startMs {
            for word in candidateWords { available[word, default: 0] += 1 }
        }
        var contained = 0
        for word in micWords {
            guard let remaining = available[word], remaining > 0 else { continue }
            available[word] = remaining - 1
            contained += 1
        }
        if micWords.count <= shortSegmentWords { return contained == micWords.count }
        return Double(contained) / Double(micWords.count) >= echoContainment
    }

    /// Lower-cased words with punctuation removed. Letters keep their diacritics, so ä and a stay distinct.
    static func words(in text: String) -> [String] {
        var words: [String] = []
        var current = ""
        for character in text.precomposedStringWithCanonicalMapping.lowercased() {
            if character == "'" || character == "’" { continue }
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }
}
