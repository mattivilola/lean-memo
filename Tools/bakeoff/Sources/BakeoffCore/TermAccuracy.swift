// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Accuracy of names and terms that must be written exactly.
public struct TermScore: Codable, Equatable, Sendable {
    public var expected: Int
    public var found: Int

    public init(expected: Int, found: Int) {
        self.expected = expected
        self.found = found
    }

    public var rate: Double? { expected == 0 ? nil : Double(found) / Double(expected) }

    public static func + (lhs: TermScore, rhs: TermScore) -> TermScore {
        TermScore(expected: lhs.expected + rhs.expected, found: lhs.found + rhs.found)
    }
}

public enum TermAccuracy {
    /// Scores `terms` against one reference and hypothesis.
    ///
    /// A term counts once per occurrence in the reference. An occurrence in the
    /// hypothesis is a case-insensitive match (after NFC) that is not directly
    /// preceded or followed by a letter or digit, so an inflected form such as
    /// `Nokialla` does not match the term `Nokia`. For each term the number found
    /// is capped at the number expected. Terms absent from the reference are ignored.
    public static func score(terms: [String], reference: String, hypothesis: String) -> TermScore {
        let referenceScalars = fold(reference)
        let hypothesisScalars = fold(hypothesis)
        var total = TermScore(expected: 0, found: 0)
        for term in terms {
            let needle = fold(term.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !needle.isEmpty else { continue }
            let expected = occurrences(of: needle, in: referenceScalars)
            guard expected > 0 else { continue }
            let found = min(expected, occurrences(of: needle, in: hypothesisScalars))
            total = total + TermScore(expected: expected, found: found)
        }
        return total
    }

    private static func fold(_ text: String) -> [Unicode.Scalar] {
        Array(text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars)
    }

    private static func occurrences(of needle: [Unicode.Scalar], in haystack: [Unicode.Scalar]) -> Int {
        guard haystack.count >= needle.count else { return 0 }
        var count = 0
        var start = 0
        while start + needle.count <= haystack.count {
            if haystack[start..<start + needle.count].elementsEqual(needle),
                start == 0 || !isWordCharacter(haystack[start - 1]),
                start + needle.count == haystack.count || !isWordCharacter(haystack[start + needle.count])
            {
                count += 1
                start += needle.count
            } else {
                start += 1
            }
        }
        return count
    }

    private static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }
}
