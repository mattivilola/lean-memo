// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

public final class AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    private init(writer: any DatabaseWriter) throws {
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

    private static var migrator: DatabaseMigrator {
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
        return migrator
    }
}
