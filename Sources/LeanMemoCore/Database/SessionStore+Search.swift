// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

extension SessionStore {
    /// The sessions with at least one transcript segment that contains every indexed term of `query`, by session id.
    /// Empty when the query has no indexed term. Reads off the calling actor and stops when the calling task is cancelled.
    public func searchTranscripts(_ query: SearchQuery) async throws -> [Int64: TranscriptMatch] {
        guard !query.indexedTerms.isEmpty else { return [:] }
        let expression = query.matchExpression
        return try await database.writer.read { db in
            // With one MIN() in the query, SQLite takes the bare `text` column from the row that has the minimum.
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT segment.sessionID, COUNT(*) AS count, MIN(segment.startMs) AS firstStartMs, segment.text AS firstText
                    FROM segment_fts JOIN segment ON segment.id = segment_fts.rowid
                    WHERE segment_fts MATCH ?
                    GROUP BY segment.sessionID
                    """,
                arguments: [expression])
            var matches: [Int64: TranscriptMatch] = [:]
            while let row = try rows.next() {
                matches[row["sessionID"]] = TranscriptMatch(count: row["count"], firstStartMs: row["firstStartMs"], firstText: row["firstText"])
            }
            return matches
        }
    }
}

extension SessionStore {
    /// The sessions with at least one screenshot whose recognised text and description together contain every indexed term of `query`,
    /// by session id. A screenshot that belongs to no recording is not searched. Sessions kept from the AI are searched too: this
    /// search never leaves the Mac. Empty when the query has no indexed term.
    public func searchScreenshots(_ query: SearchQuery) async throws -> [Int64: ScreenshotMatch] {
        guard !query.indexedTerms.isEmpty else { return [:] }
        let expression = query.matchExpression
        let terms = query.indexedTerms
        return try await database.writer.read { db in
            // With one MIN() in the query, SQLite takes the bare columns from the row that has the minimum.
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT screenshot.sessionID, COUNT(*) AS count, MIN(screenshot.takenAt) AS firstTakenAt, screenshot.id AS firstID,
                           screenshot.offsetMs AS firstOffsetMs, screenshot.text AS firstText, screenshot.descriptionText AS firstDescription
                    FROM screenshot_fts JOIN screenshot ON screenshot.id = screenshot_fts.rowid
                    WHERE screenshot_fts MATCH ? AND screenshot.sessionID IS NOT NULL
                    GROUP BY screenshot.sessionID
                    """,
                arguments: [expression])
            var matches: [Int64: ScreenshotMatch] = [:]
            while let row = try rows.next() {
                matches[row["sessionID"]] = ScreenshotMatch(
                    count: row["count"], firstScreenshotID: row["firstID"], firstOffsetMs: row["firstOffsetMs"],
                    text: ScreenshotMatch.text(recognised: row["firstText"], description: row["firstDescription"], terms: terms))
            }
            return matches
        }
    }
}
