// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// What the person typed in the Library's search field, split into the words it is looking for.
///
/// A session matches when every term is in its title, or when one of its transcript segments contains every *indexed* term.
/// The transcript index is a trigram index, which cannot answer a term of fewer than three characters, so shorter terms are not
/// looked for in transcripts; they still count when the title is searched.
public struct SearchQuery: Equatable, Sendable {
    /// The shortest term, in characters, that the transcript index can answer.
    public static let minimumIndexedLength = 3

    /// Every word of the text, in the order typed.
    public let terms: [String]
    /// The terms of at least `minimumIndexedLength` characters.
    public let indexedTerms: [String]

    public init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        indexedTerms = terms.filter { $0.count >= Self.minimumIndexedLength }
    }

    public var isEmpty: Bool { terms.isEmpty }

    /// Whether a title contains every term, ignoring case and diacritics. An empty query matches every title.
    public func matchesTitle(_ title: String) -> Bool {
        TextMatches.contains(title, allOf: terms)
    }

    /// The FTS5 expression for the indexed terms: each one a quoted string, so none of its characters is query syntax, joined by `AND`.
    var matchExpression: String {
        quotedTerms.joined(separator: " AND ")
    }

    /// The same quoted terms joined by `OR`, for a segment that contains any of them.
    var anyTermExpression: String {
        quotedTerms.joined(separator: " OR ")
    }

    private var quotedTerms: [String] {
        indexedTerms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
    }
}

/// Finding words in text the way the Library's search does: ignoring case and diacritics.
public enum TextMatches {
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Whether `text` contains every term. True when there are no terms.
    public static func contains(_ text: String, allOf terms: [String]) -> Bool {
        terms.allSatisfy { text.range(of: $0, options: options) != nil }
    }

    /// Where any of the terms is in `text`, in order, with overlapping or touching ranges joined.
    public static func ranges(in text: String, terms: [String]) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for term in terms where !term.isEmpty {
            var start = text.startIndex
            while start < text.endIndex, let range = text.range(of: term, options: options, range: start..<text.endIndex) {
                found.append(range)
                start = range.upperBound
            }
        }
        found.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for range in found {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}

/// A piece of a transcript for a list row: about 80 characters around the first term found, with the terms located inside it.
public struct SearchSnippet: Equatable, Sendable {
    /// About this many characters of the text are kept.
    public static let length = 80
    /// How much of the text before the first term is kept, so the term does not sit at the very start.
    private static let lead = 24

    /// The kept text, with "…" at the start and the end where it was cut.
    public var text: String
    /// Where the terms are in `text`, in order.
    public var ranges: [Range<String.Index>]

    public static func make(text: String, terms: [String]) -> SearchSnippet {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let first = TextMatches.ranges(in: flat, terms: terms).first
        guard flat.count > length else { return SearchSnippet(text: flat, ranges: TextMatches.ranges(in: flat, terms: terms)) }

        var start = flat.startIndex
        if let first { start = flat.index(first.lowerBound, offsetBy: -lead, limitedBy: flat.startIndex) ?? flat.startIndex }
        var end = flat.index(start, offsetBy: length, limitedBy: flat.endIndex) ?? flat.endIndex
        if end == flat.endIndex {
            start = flat.index(end, offsetBy: -length, limitedBy: flat.startIndex) ?? flat.startIndex
        }
        // The first term is kept whole, and the cuts fall between words.
        if let first, end < first.upperBound { end = first.upperBound }
        if start > flat.startIndex, !flat[flat.index(before: start)].isWhitespace, !flat[start].isWhitespace {
            let limit = first?.lowerBound ?? end
            if let space = flat[start..<limit].firstIndex(where: \.isWhitespace) {
                start = flat.index(after: space)
            } else {
                start = flat[..<start].lastIndex(where: \.isWhitespace).map { flat.index(after: $0) } ?? flat.startIndex
            }
        }
        if end < flat.endIndex, !flat[flat.index(before: end)].isWhitespace, !flat[end].isWhitespace {
            let limit = min(first?.upperBound ?? start, end)
            if let space = flat[limit..<end].lastIndex(where: \.isWhitespace) {
                end = space
            } else {
                end = flat[end...].firstIndex(where: \.isWhitespace) ?? flat.endIndex
            }
        }
        let body = flat[start..<end].trimmingCharacters(in: .whitespaces)
        let snippet = (start > flat.startIndex ? "…" : "") + body + (end < flat.endIndex ? "…" : "")
        return SearchSnippet(text: snippet, ranges: TextMatches.ranges(in: snippet, terms: terms))
    }
}

/// What a transcript search found in one session.
public struct TranscriptMatch: Equatable, Sendable {
    /// How many segments of the session contain every indexed term.
    public var count: Int
    /// Where the earliest of those segments starts, in milliseconds from the start of the audio.
    public var firstStartMs: Int
    /// The text of that segment.
    public var firstText: String

    public init(count: Int, firstStartMs: Int, firstText: String) {
        self.count = count
        self.firstStartMs = firstStartMs
        self.firstText = firstText
    }
}

/// What a search found in the screenshots of one session.
public struct ScreenshotMatch: Equatable, Sendable {
    /// How many screenshots of the session contain every indexed term, in their recognised text and description together.
    public var count: Int
    /// The earliest of those screenshots.
    public var firstScreenshotID: Int64
    /// Where it was taken, in milliseconds from the start of the recording.
    public var firstOffsetMs: Int?
    /// The text of that screenshot the terms were found in: the recognised text or the description, whichever has them.
    public var text: String

    public init(count: Int, firstScreenshotID: Int64, firstOffsetMs: Int?, text: String) {
        self.count = count
        self.firstScreenshotID = firstScreenshotID
        self.firstOffsetMs = firstOffsetMs
        self.text = text
    }

    /// The one of the two texts that has every term, the recognised text first; when neither has them all, the one that has the
    /// first term. Empty when the screenshot has no text.
    static func text(recognised: String?, description: String?, terms: [String]) -> String {
        let candidates = [recognised, description].compactMap { $0 }.filter { !$0.isEmpty }
        if let complete = candidates.first(where: { TextMatches.contains($0, allOf: terms) }) { return complete }
        if let term = terms.first, let partial = candidates.first(where: { TextMatches.contains($0, allOf: [term]) }) { return partial }
        return candidates.first ?? ""
    }
}
