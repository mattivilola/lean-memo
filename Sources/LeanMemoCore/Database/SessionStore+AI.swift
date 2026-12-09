// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

extension SessionStore {
    // MARK: Notes

    /// Saves the notes of a session, replacing the ones it had. Throws when the session does not exist.
    public func saveNotes(_ notes: SessionNotes) throws {
        try database.writer.write { db in
            guard try Session.fetchOne(db, key: notes.sessionID) != nil else { throw SessionStoreError.sessionNotFound(notes.sessionID) }
            try notes.save(db)
        }
    }

    public func notes(for sessionID: Int64) throws -> SessionNotes? {
        try database.writer.read { db in try SessionNotes.fetchOne(db, key: sessionID) }
    }

    /// The notes of a session, nil while it has none. Follows changes.
    public func observeNotes(for sessionID: Int64) -> AsyncValueObservation<SessionNotes?> {
        ValueObservation
            .tracking { db in try SessionNotes.fetchOne(db, key: sessionID) }
            .values(in: database.writer)
    }

    public func deleteNotes(for sessionID: Int64) throws {
        try database.writer.write { db in
            _ = try SessionNotes.deleteOne(db, key: sessionID)
        }
    }

    // MARK: Kept from the AI

    /// Keeps a session from the AI, or allows it again. Its existing notes are left as they are.
    public func setAIExcluded(_ isExcluded: Bool, for sessionID: Int64) throws {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE session SET aiExcluded = ? WHERE id = ?", arguments: [isExcluded, sessionID])
        }
    }

    // MARK: Ask

    /// The languages of the transcripts the AI may see, without repeats, sorted.
    public func transcriptLanguages() throws -> [String] {
        try database.writer.read { db in
            try String.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT transcriptLanguage FROM session
                    WHERE transcriptLanguage IS NOT NULL AND transcriptLanguage != '' AND aiExcluded = 0
                    ORDER BY transcriptLanguage
                    """)
        }
    }

    /// The paragraphs that contain the best matches for any of `terms`, for a question about all meetings.
    ///
    /// The index is the one of the Library's search (see `SearchQuery`); terms are joined with `OR`, so a segment needs to contain only
    /// one of them. At most `maxSegments` segments are taken, best match first, and never from a session kept from the AI. Each is
    /// widened to the paragraph it is part of, and a paragraph that several segments belong to is taken once. Paragraphs are
    /// taken in order of match quality while they fit in `maxCharacters` characters of text, and are returned by the date of their
    /// meeting, then by time. Empty when no term is long enough for the index.
    public func excerpts(
        matching terms: [String], maxSegments: Int = 60, maxCharacters: Int = 60_000
    ) async throws -> [TranscriptExcerpt] {
        let query = SearchQuery(terms.joined(separator: " "))
        guard !query.indexedTerms.isEmpty else { return [] }
        let expression = query.anyTermExpression
        return try await database.writer.read { db in
            let hits = try Segment.fetchAll(
                db,
                sql: """
                    SELECT segment.* FROM segment_fts
                    JOIN segment ON segment.id = segment_fts.rowid
                    JOIN session ON session.id = segment.sessionID
                    WHERE segment_fts MATCH ? AND session.aiExcluded = 0
                    ORDER BY bm25(segment_fts), segment.id
                    LIMIT ?
                    """,
                arguments: [expression, maxSegments])
            var sessions: [Int64: (session: Session, paragraphs: [TranscriptParagraph])] = [:]
            var taken: Set<TranscriptParagraphKey> = []
            var characters = 0
            var excerpts: [(startedAt: Date, excerpt: TranscriptExcerpt)] = []
            for hit in hits {
                if sessions[hit.sessionID] == nil {
                    guard let session = try Session.fetchOne(db, key: hit.sessionID) else { continue }
                    sessions[hit.sessionID] = (session, TranscriptParagraph.merging(try Self.segmentRequest(hit.sessionID).fetchAll(db)))
                }
                guard let entry = sessions[hit.sessionID],
                      let paragraph = entry.paragraphs.first(where: { $0.contains(hit) }),
                      taken.insert(TranscriptParagraphKey(sessionID: hit.sessionID, paragraphID: paragraph.id)).inserted,
                      characters + paragraph.text.count <= maxCharacters
                else { continue }
                characters += paragraph.text.count
                excerpts.append((
                    entry.session.startedAt,
                    TranscriptExcerpt(
                        sessionID: hit.sessionID, title: entry.session.title, startedAt: entry.session.startedAt, startMs: paragraph.startMs,
                        track: paragraph.track, text: paragraph.text)))
            }
            return excerpts
                .sorted { ($0.startedAt, $0.excerpt.sessionID, $0.excerpt.startMs) < ($1.startedAt, $1.excerpt.sessionID, $1.excerpt.startMs) }
                .map(\.excerpt)
        }
    }

    /// Every paragraph of a session as excerpts, for a question about one meeting. Empty when the session does not exist or is kept
    /// from the AI.
    public func excerpts(forSession sessionID: Int64) throws -> [TranscriptExcerpt] {
        try database.writer.read { db in
            guard let session = try Session.fetchOne(db, key: sessionID), !session.aiExcluded else { return [] }
            return TranscriptParagraph.merging(try Self.segmentRequest(sessionID).fetchAll(db)).map {
                TranscriptExcerpt(
                    sessionID: sessionID, title: session.title, startedAt: session.startedAt, startMs: $0.startMs, track: $0.track, text: $0.text)
            }
        }
    }
}

extension SessionStore {
    /// The screenshots that contain the best matches for any of `terms`, for a question about all meetings: at most `maxScreenshots`,
    /// best match first, and never from a session kept from the AI or from a picture that belongs to no recording. Pictures are
    /// taken in order of match quality while their text fits in `maxCharacters` characters, and are returned by the date of
    /// their meeting, then by time. Empty when no term is long enough for the index.
    public func screenshotExcerpts(
        matching terms: [String], maxScreenshots: Int = 20, maxCharacters: Int
    ) async throws -> [ScreenshotExcerpt] {
        let query = SearchQuery(terms.joined(separator: " "))
        guard !query.indexedTerms.isEmpty, maxCharacters > 0 else { return [] }
        let expression = query.anyTermExpression
        return try await database.writer.read { db in
            let hits = try Screenshot.fetchAll(
                db,
                sql: """
                    SELECT screenshot.* FROM screenshot_fts
                    JOIN screenshot ON screenshot.id = screenshot_fts.rowid
                    JOIN session ON session.id = screenshot.sessionID
                    WHERE screenshot_fts MATCH ? AND session.aiExcluded = 0
                    ORDER BY bm25(screenshot_fts), screenshot.id
                    LIMIT ?
                    """,
                arguments: [expression, maxScreenshots])
            var sessions: [Int64: Session] = [:]
            var characters = 0
            var excerpts: [ScreenshotExcerpt] = []
            for hit in hits {
                guard let sessionID = hit.sessionID else { continue }
                if sessions[sessionID] == nil { sessions[sessionID] = try Session.fetchOne(db, key: sessionID) }
                guard let session = sessions[sessionID], let excerpt = Self.excerpt(of: hit, in: session),
                      characters + excerpt.text.count <= maxCharacters
                else { continue }
                characters += excerpt.text.count
                excerpts.append(excerpt)
            }
            return excerpts.sorted { ($0.startedAt, $0.sessionID, $0.offsetMs) < ($1.startedAt, $1.sessionID, $1.offsetMs) }
        }
    }

    /// Every screenshot of a session that has something to say, in the order they were taken, for a question about one meeting. Empty
    /// when the session does not exist or is kept from the AI.
    public func screenshotExcerpts(forSession sessionID: Int64) throws -> [ScreenshotExcerpt] {
        try database.writer.read { db in
            guard let session = try Session.fetchOne(db, key: sessionID), !session.aiExcluded else { return [] }
            return try Self.screenshotRequest(sessionID).fetchAll(db).compactMap { Self.excerpt(of: $0, in: session) }
        }
    }

    private static func excerpt(of screenshot: Screenshot, in session: Session) -> ScreenshotExcerpt? {
        let text = screenshot.textForAI
        guard let id = screenshot.id, let sessionID = session.id, !text.isEmpty else { return nil }
        let offset = screenshot.offsetMs ?? max(Int(screenshot.takenAt.timeIntervalSince(session.startedAt) * 1000), 0)
        return ScreenshotExcerpt(
            sessionID: sessionID, screenshotID: id, title: session.title, startedAt: session.startedAt, offsetMs: offset,
            kind: screenshot.description?.kind, screenshotTitle: screenshot.description?.title, text: text)
    }
}

private struct TranscriptParagraphKey: Hashable {
    var sessionID: Int64
    var paragraphID: Int64
}

extension TranscriptParagraph {
    /// Whether `segment` is part of this paragraph: on its side, and within its time.
    fileprivate func contains(_ segment: Segment) -> Bool {
        track == segment.track && startMs <= segment.startMs && segment.endMs <= endMs
    }
}
