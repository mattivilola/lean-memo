// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

public enum SessionStoreError: Error, Equatable, Sendable {
    case sessionNotFound(Int64)
}

public final class SessionStore: Sendable {
    public let database: AppDatabase
    public let storage: StorageLocation

    public init(database: AppDatabase, storage: StorageLocation) {
        self.database = database
        self.storage = storage
    }

    // MARK: Sessions

    public func createSession(
        kind: Session.Kind,
        appID: String?,
        appName: String?,
        title: String,
        startedAt: Date,
        calendar: Calendar,
        fileManager: FileManager = .default
    ) throws -> Session {
        let folder = try storage.makeSessionFolder(startedAt: startedAt, title: title, calendar: calendar, fileManager: fileManager)
        var session = Session(
            kind: kind, appID: appID, appName: appName, title: title, startedAt: startedAt,
            status: .recording, folderPath: folder, consentLineCopied: false
        )
        try database.writer.write { db in try session.insert(db) }
        return session
    }

    public func session(id: Int64) throws -> Session? {
        try database.writer.read { db in try Session.fetchOne(db, key: id) }
    }

    public func setAudioFile(_ file: String, for sessionID: Int64) throws {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE session SET audioFile = ? WHERE id = ?", arguments: [file, sessionID])
        }
    }

    public func finishSession(id: Int64, endedAt: Date) throws {
        try database.writer.write { db in
            guard var session = try Session.fetchOne(db, key: id) else { throw SessionStoreError.sessionNotFound(id) }
            session.status = .done
            session.endedAt = endedAt
            session.awaitTranscription()
            try session.update(db)
            try Self.closeOpenMarkers(db, session: session, endedAt: endedAt)
        }
    }

    private static func closeOpenMarkers(_ db: Database, session: Session, endedAt: Date) throws {
        let endMs = Int((endedAt.timeIntervalSince(session.startedAt) * 1000).rounded())
        try db.execute(
            sql: "UPDATE session_marker SET endMs = ? WHERE sessionID = ? AND endMs IS NULL",
            arguments: [max(endMs, 0), session.id]
        )
    }

    public func markInterrupted(id: Int64, endedAt: Date) throws {
        try database.writer.write { db in
            guard var session = try Session.fetchOne(db, key: id) else { throw SessionStoreError.sessionNotFound(id) }
            session.status = .interrupted
            session.endedAt = endedAt
            session.awaitTranscription()
            try session.update(db)
            try Self.closeOpenMarkers(db, session: session, endedAt: endedAt)
        }
    }

    public func markInterruptedSessions(endedAt: Date) throws -> [Session] {
        try database.writer.write { db in
            var interrupted = try Session.filter(Column("status") == Session.Status.recording.rawValue).order(Column("id")).fetchAll(db)
            for index in interrupted.indices {
                interrupted[index].status = .interrupted
                interrupted[index].endedAt = endedAt
                interrupted[index].awaitTranscription()
                try interrupted[index].update(db)
                try Self.closeOpenMarkers(db, session: interrupted[index], endedAt: endedAt)
            }
            return interrupted
        }
    }

    public func renameSession(id: Int64, title: String) throws {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE session SET title = ?, titleIsAutomatic = 0 WHERE id = ?", arguments: [title, id])
        }
    }

    public func setConsentLineCopied(id: Int64) throws {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE session SET consentLineCopied = 1 WHERE id = ?", arguments: [id])
        }
    }

    public func deleteSession(id: Int64, fileManager: FileManager = .default) throws {
        try database.writer.write { db in
            guard let session = try Session.fetchOne(db, key: id) else { return }
            let folder = storage.url(forRelativePath: session.folderPath)
            if fileManager.fileExists(atPath: folder.path) {
                try fileManager.removeItem(at: folder)
            }
            _ = try session.delete(db)
        }
    }

    public func removeAudio(for sessionID: Int64, fileManager: FileManager = .default) throws {
        try database.writer.write { db in
            guard let session = try Session.fetchOne(db, key: sessionID), let audioFile = session.audioFile else { return }
            let file = storage.url(forRelativePath: session.folderPath).appending(path: audioFile)
            if fileManager.fileExists(atPath: file.path) {
                try fileManager.removeItem(at: file)
            }
            // Without the audio a transcript that is not finished can never be made, so the session stops waiting for one.
            let transcriptStatus = session.transcriptStatus == .done ? Session.TranscriptStatus.done : .none
            try db.execute(
                sql: "UPDATE session SET audioFile = NULL, transcriptStatus = ? WHERE id = ?", arguments: [transcriptStatus.rawValue, sessionID])
        }
    }

    public func sessions(onDayContaining date: Date, calendar: Calendar) throws -> [Session] {
        try database.writer.read { db in try Self.dayRequest(date, calendar).fetchAll(db) }
    }

    /// The recordings a clean-up of this age would cover: finished or interrupted ones that ended (or, without an end, started)
    /// before the cut-off, oldest first. A recording in progress is never included.
    public func candidates(olderThan age: CleanUp.Age, now: Date) throws -> [Session] {
        try database.writer.read { db in
            var request = Session.filter(Column("status") != Session.Status.recording.rawValue)
            if let cutoff = age.cutoff(now: now) {
                request = request.filter(sql: "COALESCE(endedAt, startedAt) < ?", arguments: [cutoff])
            }
            return try request.order(sql: "COALESCE(endedAt, startedAt), id").fetchAll(db)
        }
    }

    public func allSessions() throws -> [Session] {
        try database.writer.read { db in try Self.newestFirst(Session.all()).fetchAll(db) }
    }

    public func observeSessions(onDayContaining date: Date, calendar: Calendar) -> AsyncValueObservation<[Session]> {
        ValueObservation
            .tracking { db in try Self.dayRequest(date, calendar).fetchAll(db) }
            .values(in: database.writer)
    }

    public func sessionSummaries() throws -> [SessionSummary] {
        try database.writer.read { db in try SessionSummary.request.fetchAll(db) }
    }

    /// Every session, newest first, as the lightweight rows of the library list. Follows changes to the table.
    public func observeSessions() -> AsyncValueObservation<[SessionSummary]> {
        ValueObservation
            .tracking { db in try SessionSummary.request.fetchAll(db) }
            .values(in: database.writer)
    }

    public func markers(for sessionID: Int64) throws -> [SessionMarker] {
        try database.writer.read { db in
            try SessionMarker.filter(Column("sessionID") == sessionID).order(Column("startMs"), Column("id")).fetchAll(db)
        }
    }

    private static func newestFirst(_ request: QueryInterfaceRequest<Session>) -> QueryInterfaceRequest<Session> {
        request.order(Column("startedAt").desc, Column("id").desc)
    }

    private static func dayRequest(_ date: Date, _ calendar: Calendar) -> QueryInterfaceRequest<Session> {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return newestFirst(Session.filter(Column("startedAt") >= start && Column("startedAt") < end))
    }

    // MARK: Transcripts

    public func setTranscriptStatus(_ status: Session.TranscriptStatus, for sessionID: Int64) throws {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE session SET transcriptStatus = ? WHERE id = ?", arguments: [status.rawValue, sessionID])
        }
    }

    /// Queues the transcript of a finished session again. Does nothing for a session without audio or one still recording.
    public func requestTranscription(for sessionID: Int64) throws {
        try database.writer.write { db in
            try db.execute(
                sql: "UPDATE session SET transcriptStatus = ? WHERE id = ? AND audioFile IS NOT NULL AND status != ?",
                arguments: [Session.TranscriptStatus.pending.rawValue, sessionID, Session.Status.recording.rawValue]
            )
        }
    }

    /// Replaces the session's segments and marks the transcript done, in one transaction.
    public func saveTranscript(for sessionID: Int64, segments: [Segment], language: String?, model: String) throws {
        try database.writer.write { db in
            guard try Session.fetchOne(db, key: sessionID) != nil else { throw SessionStoreError.sessionNotFound(sessionID) }
            try db.execute(sql: "DELETE FROM segment WHERE sessionID = ?", arguments: [sessionID])
            for var segment in segments {
                segment.id = nil
                segment.sessionID = sessionID
                try segment.insert(db)
            }
            try db.execute(
                sql: "UPDATE session SET transcriptStatus = ?, transcriptLanguage = ?, transcriptModel = ? WHERE id = ?",
                arguments: [Session.TranscriptStatus.done.rawValue, language, model, sessionID]
            )
        }
    }

    public func segments(for sessionID: Int64) throws -> [Segment] {
        try database.writer.read { db in try Self.segmentRequest(sessionID).fetchAll(db) }
    }

    public func observeSegments(for sessionID: Int64) -> AsyncValueObservation<[Segment]> {
        ValueObservation
            .tracking { db in try Self.segmentRequest(sessionID).fetchAll(db) }
            .values(in: database.writer)
    }

    /// Sessions with audio whose transcript is queued or was interrupted by a quit, oldest first.
    public func sessionsAwaitingTranscription() throws -> [Session] {
        try database.writer.read { db in
            try Session
                .filter(Column("status") != Session.Status.recording.rawValue)
                .filter(Column("audioFile") != nil)
                .filter([Session.TranscriptStatus.pending, .running].map(\.rawValue).contains(Column("transcriptStatus")))
                .order(Column("startedAt"), Column("id"))
                .fetchAll(db)
        }
    }

    static func segmentRequest(_ sessionID: Int64) -> QueryInterfaceRequest<Segment> {
        Segment.filter(Column("sessionID") == sessionID).order(Column("startMs"), Column("id"))
    }

    // MARK: Markers

    public func openMarker(sessionID: Int64, kind: SessionMarker.Kind, startMs: Int) throws {
        try database.writer.write { db in
            var marker = SessionMarker(sessionID: sessionID, kind: kind, startMs: startMs)
            try marker.insert(db)
        }
    }

    public func closeMarker(sessionID: Int64, kind: SessionMarker.Kind, endMs: Int) throws {
        try database.writer.write { db in
            try db.execute(
                sql: "UPDATE session_marker SET endMs = ? WHERE sessionID = ? AND kind = ? AND endMs IS NULL",
                arguments: [endMs, sessionID, kind.rawValue]
            )
        }
    }

    // MARK: Exclusions

    public func excludedAppIDs() throws -> Set<String> {
        try database.writer.read { db in
            try Set(String.fetchAll(db, Exclusion.filter(Column("kind") == Exclusion.Kind.app.rawValue).select(Column("pattern"))))
        }
    }

    public func addAppExclusion(_ appID: String) throws {
        try database.writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO exclusion (kind, pattern) VALUES (?, ?)", arguments: [Exclusion.Kind.app.rawValue, appID])
        }
    }

    public func removeAppExclusion(_ appID: String) throws {
        try database.writer.write { db in
            try db.execute(sql: "DELETE FROM exclusion WHERE kind = ? AND pattern = ?", arguments: [Exclusion.Kind.app.rawValue, appID])
        }
    }
}
