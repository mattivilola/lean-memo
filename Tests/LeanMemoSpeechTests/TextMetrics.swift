// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Plain word comparison for the end-to-end checks: lower case, everything that is not a letter or digit is a space.
enum TextMetrics {
    static func normalizedWords(_ text: String) -> [String] {
        text.precomposedStringWithCanonicalMapping.lowercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined()
            .split(separator: " ").map(String.init)
    }

    struct Alignment {
        var referenceCount: Int
        var substitutions = 0
        var deletions = 0
        var insertions = 0
        var longestDeletionRun = 0
        var longestInsertionRun = 0

        var wordErrorRate: Double { Double(substitutions + deletions + insertions) / Double(max(referenceCount, 1)) }
    }

    static func align(reference: [String], hypothesis: [String]) -> Alignment {
        let rows = reference.count + 1
        let columns = hypothesis.count + 1
        var cost = [UInt32](repeating: 0, count: rows * columns)
        for row in 0..<rows { cost[row * columns] = UInt32(row) }
        for column in 0..<columns { cost[column] = UInt32(column) }
        for row in 1..<rows {
            for column in 1..<columns {
                let substitution = cost[(row - 1) * columns + column - 1] + (reference[row - 1] == hypothesis[column - 1] ? 0 : 1)
                cost[row * columns + column] = min(substitution, cost[(row - 1) * columns + column] + 1, cost[row * columns + column - 1] + 1)
            }
        }
        var result = Alignment(referenceCount: reference.count)
        var row = reference.count
        var column = hypothesis.count
        var deletionRun = 0
        var insertionRun = 0
        func endRuns() {
            result.longestDeletionRun = max(result.longestDeletionRun, deletionRun)
            result.longestInsertionRun = max(result.longestInsertionRun, insertionRun)
            deletionRun = 0
            insertionRun = 0
        }
        while row > 0 || column > 0 {
            let here = cost[row * columns + column]
            if row > 0, column > 0, here == cost[(row - 1) * columns + column - 1] + (reference[row - 1] == hypothesis[column - 1] ? 0 : 1) {
                if reference[row - 1] != hypothesis[column - 1] { result.substitutions += 1 }
                endRuns()
                row -= 1
                column -= 1
            } else if row > 0, here == cost[(row - 1) * columns + column] + 1 {
                result.deletions += 1
                deletionRun += 1
                row -= 1
            } else {
                result.insertions += 1
                insertionRun += 1
                column -= 1
            }
        }
        endRuns()
        return result
    }

    static func wordErrorRate(reference: String, hypothesis: String) -> Double {
        align(reference: normalizedWords(reference), hypothesis: normalizedWords(hypothesis)).wordErrorRate
    }
}
