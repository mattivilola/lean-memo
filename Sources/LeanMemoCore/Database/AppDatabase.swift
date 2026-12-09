// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

public final class AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// Opens (creating if needed) the database file at `url`.
    public convenience init(url: URL, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        try self.init(writer: DatabasePool(path: url.path, configuration: configuration))
    }

    /// A private in-memory database for tests and previews.
    public static func inMemory() throws -> AppDatabase {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        return try AppDatabase(writer: DatabaseQueue(configuration: configuration))
    }

    /// Closes every connection, so the database files can be moved. The database must not be used afterwards.
    public func close() throws {
        try writer.close()
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "session") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("kind", .text).notNull()
                t.column("appID", .text)
                t.column("appName", .text)
                t.column("title", .text).notNull()
                t.column("startedAt", .datetime).notNull()
                t.column("endedAt", .datetime)
                t.column("status", .text).notNull()
                t.column("folderPath", .text).notNull()
                t.column("audioFile", .text)
                t.column("consentLineCopied", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "session_on_startedAt", on: "session", columns: ["startedAt"])
            try db.create(table: "session_marker") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sessionID", .integer).notNull().references("session", onDelete: .cascade)
                t.column("kind", .text).notNull()
                t.column("startMs", .integer).notNull()
                t.column("endMs", .integer)
            }
            try db.create(table: "exclusion") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("kind", .text).notNull()
                t.column("pattern", .text).notNull()
                t.uniqueKey(["kind", "pattern"])
            }
        }
        migrator.registerMigration("v2") { db in
            try db.alter(table: "session") { t in
                t.add(column: "transcriptStatus", .text).notNull().defaults(to: Session.TranscriptStatus.none.rawValue)
                t.add(column: "transcriptLanguage", .text)
                t.add(column: "transcriptModel", .text)
            }
            try db.create(table: "segment") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sessionID", .integer).notNull().references("session", onDelete: .cascade)
                t.column("track", .text).notNull()
                t.column("startMs", .integer).notNull()
                t.column("endMs", .integer).notNull()
                t.column("text", .text).notNull()
                t.column("language", .text)
            }
            try db.create(index: "segment_on_sessionID_startMs", on: "segment", columns: ["sessionID", "startMs"])
        }
        migrator.registerMigration("v3") { db in
            try db.create(table: "screenshot") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sessionID", .integer).references("session", onDelete: .cascade)
                t.column("takenAt", .datetime).notNull()
                t.column("offsetMs", .integer)
                t.column("relativePath", .text).notNull()
                t.column("width", .integer).notNull()
                t.column("height", .integer).notNull()
                t.column("displayName", .text).notNull()
                t.column("text", .text)
                t.column("textStatus", .text).notNull().defaults(to: Screenshot.TextStatus.pending.rawValue)
            }
            try db.create(index: "screenshot_on_sessionID", on: "screenshot", columns: ["sessionID"])
            try db.create(index: "screenshot_on_takenAt", on: "screenshot", columns: ["takenAt"])
        }
        // Substring search over the transcripts. A trigram index finds `budjet` in `budjetissa` without a stemmer, which matters for
        // inflected languages such as Finnish. The text is not stored twice: the index reads it from `segment`, and triggers keep it in step.
        migrator.registerMigration("v4") { db in
            try db.create(virtualTable: "segment_fts", using: FTS5()) { t in
                t.synchronize(withTable: "segment")
                t.tokenizer = FTS5TokenizerDescriptor(components: ["trigram", "case_sensitive", "0", "remove_diacritics", "1"])
                t.column("text")
            }
        }
        // A meeting can be kept from the AI, and the AI's notes for a meeting are stored with where they were written.
        migrator.registerMigration("v5") { db in
            try db.alter(table: "session") { t in
                t.add(column: "aiExcluded", .boolean).notNull().defaults(to: false)
            }
            try db.create(table: "note") { t in
                t.primaryKey("sessionID", .integer).references("session", onDelete: .cascade)
                t.column("content", .text).notNull()
                t.column("model", .text).notNull()
                t.column("endpointHost", .text).notNull()
                t.column("isLocal", .boolean).notNull()
                t.column("createdAt", .datetime).notNull()
            }
        }
        // Where and with whom a recording was made, and why a screenshot was taken.
        migrator.registerMigration("v6") { db in
            try db.alter(table: "session") { t in
                t.add(column: "latitude", .double)
                t.add(column: "longitude", .double)
                t.add(column: "placeName", .text)
                t.add(column: "eventTitle", .text)
                t.add(column: "eventLocation", .text)
            }
            try db.create(table: "session_attendee") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sessionID", .integer).notNull().references("session", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("email", .text)
                t.column("isOrganizer", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "session_attendee_on_sessionID", on: "session_attendee", columns: ["sessionID"])
            try db.alter(table: "screenshot") { t in
                t.add(column: "origin", .text).notNull().defaults(to: Screenshot.Origin.manual.rawValue)
            }
        }
        // What the AI wrote about a screenshot, searched like the transcripts. Every title that exists was set by someone or by the
        // calendar, so none is ever replaced by the AI's.
        migrator.registerMigration("v7") { db in
            try db.alter(table: "session") { t in
                t.add(column: "titleIsAutomatic", .boolean).notNull().defaults(to: false)
            }
            try db.alter(table: "screenshot") { t in
                t.add(column: "description", .text)
                t.add(column: "descriptionText", .text)
                t.add(column: "descriptionModel", .text)
                t.add(column: "descriptionHost", .text)
                t.add(column: "descriptionIsLocal", .boolean)
                t.add(column: "describedAt", .datetime)
            }
            try db.create(virtualTable: "screenshot_fts", using: FTS5()) { t in
                t.synchronize(withTable: "screenshot")
                t.tokenizer = FTS5TokenizerDescriptor(components: ["trigram", "case_sensitive", "0", "remove_diacritics", "1"])
                t.column("text")
                t.column("descriptionText")
            }
        }
        return migrator
    }
}
