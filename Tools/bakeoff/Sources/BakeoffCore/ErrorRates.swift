// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Edit counts from aligning a hypothesis against a reference.
public struct ErrorCounts: Codable, Equatable, Sendable {
    public var substitutions: Int
    public var deletions: Int
    public var insertions: Int
    public var referenceLength: Int

    public init(substitutions: Int = 0, deletions: Int = 0, insertions: Int = 0, referenceLength: Int = 0) {
        self.substitutions = substitutions
        self.deletions = deletions
        self.insertions = insertions
        self.referenceLength = referenceLength
    }

    public var edits: Int { substitutions + deletions + insertions }

    /// Edits divided by the reference length. With an empty reference the rate is
    /// 0 when nothing was inserted and 1 otherwise, so it never divides by zero.
    public var rate: Double {
        if referenceLength == 0 { return edits == 0 ? 0 : 1 }
        return Double(edits) / Double(referenceLength)
    }

    public static func + (lhs: ErrorCounts, rhs: ErrorCounts) -> ErrorCounts {
        ErrorCounts(
            substitutions: lhs.substitutions + rhs.substitutions,
            deletions: lhs.deletions + rhs.deletions,
            insertions: lhs.insertions + rhs.insertions,
            referenceLength: lhs.referenceLength + rhs.referenceLength)
    }
}

/// Word and character error rates computed with our own Levenshtein alignment.
public enum ErrorRates {
    /// Word error counts after normalisation.
    public static func wordErrors(reference: String, hypothesis: String) -> ErrorCounts {
        align(TextNormalizer.words(reference), TextNormalizer.words(hypothesis))
    }

    /// Character error counts. Both texts are normalised and every space is
    /// removed first, so differences in word boundaries are not counted as edits.
    public static func characterErrors(reference: String, hypothesis: String) -> ErrorCounts {
        align(compact(reference), compact(hypothesis))
    }

    /// Minimum-edit alignment of `hypothesis` against `reference`. Among
    /// alignments with the same number of edits, substitutions are preferred
    /// over deletions and insertions during the traceback.
    public static func align<Element: Equatable>(_ reference: [Element], _ hypothesis: [Element]) -> ErrorCounts {
        let rows = reference.count
        let columns = hypothesis.count
        var cost = [[Int]](repeating: [Int](repeating: 0, count: columns + 1), count: rows + 1)
        for row in 0...rows { cost[row][0] = row }
        for column in 0...columns { cost[0][column] = column }
        if rows > 0 && columns > 0 {
            for row in 1...rows {
                for column in 1...columns {
                    let substitution = cost[row - 1][column - 1] + (reference[row - 1] == hypothesis[column - 1] ? 0 : 1)
                    cost[row][column] = min(substitution, cost[row - 1][column] + 1, cost[row][column - 1] + 1)
                }
            }
        }
        var counts = ErrorCounts(referenceLength: rows)
        var row = rows
        var column = columns
        while row > 0 || column > 0 {
            if row > 0, column > 0 {
                let matches = reference[row - 1] == hypothesis[column - 1]
                if cost[row][column] == cost[row - 1][column - 1] + (matches ? 0 : 1) {
                    if !matches { counts.substitutions += 1 }
                    row -= 1
                    column -= 1
                    continue
                }
            }
            if row > 0, cost[row][column] == cost[row - 1][column] + 1 {
                counts.deletions += 1
                row -= 1
            } else {
                counts.insertions += 1
                column -= 1
            }
        }
        return counts
    }

    private static func compact(_ text: String) -> [Character] {
        Array(TextNormalizer.normalize(text).filter { $0 != " " })
    }
}
