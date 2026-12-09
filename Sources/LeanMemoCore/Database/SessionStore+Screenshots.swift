// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

extension SessionStore {
    @discardableResult
    public func insertScreenshot(_ screenshot: Screenshot) throws -> Screenshot {
        var inserted = screenshot
        inserted.id = nil
        try database.writer.write { db in try inserted.insert(db) }
        return inserted
    }

    public func screenshot(id: Int64) throws -> Screenshot? {
        try database.writer.read { db in try Screenshot.fetchOne(db, key: id) }
    }

    /// Stores the recognised text, which may be empty when the picture has none.
    public func saveScreenshotText(_ text: String, for screenshotID: Int64) throws {
        try database.writer.write { db in
            try db.execute(
                sql: "UPDATE screenshot SET text = ?, textStatus = ? WHERE id = ?",
                arguments: [text, Screenshot.TextStatus.done.rawValue, screenshotID])
        }
    }

    public func failScreenshotText(for screenshotID: Int64) throws {
        try database.writer.write { db in
            try db.execute(
                sql: "UPDATE screenshot SET text = NULL, textStatus = ? WHERE id = ?",
                arguments: [Screenshot.TextStatus.failed.rawValue, screenshotID])
        }
    }

    /// The session's screenshots in the order they were taken.
    public func screenshots(for sessionID: Int64) throws -> [Screenshot] {
        try database.writer.read { db in try Self.screenshotRequest(sessionID).fetchAll(db) }
    }

    /// The session's screenshots in the order they were taken. Follows changes, such as a description being saved.
    public func observeScreenshots(for sessionID: Int64) -> AsyncValueObservation<[Screenshot]> {
        ValueObservation
            .tracking { db in try Self.screenshotRequest(sessionID).fetchAll(db) }
            .values(in: database.writer)
    }

    static func screenshotRequest(_ sessionID: Int64) -> QueryInterfaceRequest<Screenshot> {
        Screenshot.filter(Column("sessionID") == sessionID).order(Column("takenAt"), Column("id"))
    }

    /// Saves what the AI wrote about a picture, with where it was written, replacing an earlier description. Does nothing when the
    /// picture no longer exists.
    public func saveDescription(_ description: ScreenshotDescription, source: AISource, at date: Date, for screenshotID: Int64) throws {
        try database.writer.write { db in
            guard var screenshot = try Screenshot.fetchOne(db, key: screenshotID) else { return }
            screenshot.description = description
            screenshot.descriptionText = description.searchText
            screenshot.descriptionModel = source.model
            screenshot.descriptionHost = source.host
            screenshot.descriptionIsLocal = source.isLocal
            screenshot.describedAt = date
            try screenshot.update(db)
        }
    }

    /// Takes the description off a picture, so that it is described again when notes are written.
    public func removeDescription(for screenshotID: Int64) throws {
        try database.writer.write { db in
            guard var screenshot = try Screenshot.fetchOne(db, key: screenshotID) else { return }
            screenshot.description = nil
            screenshot.descriptionText = nil
            screenshot.descriptionModel = nil
            screenshot.descriptionHost = nil
            screenshot.descriptionIsLocal = nil
            screenshot.describedAt = nil
            try screenshot.update(db)
        }
    }

    public func allScreenshots() throws -> [Screenshot] {
        try database.writer.read { db in try Screenshot.order(Column("takenAt").desc, Column("id").desc).fetchAll(db) }
    }

    /// Screenshots whose text has not been recognised yet, for example because the app quit first, oldest first.
    public func screenshotsAwaitingText() throws -> [Screenshot] {
        try database.writer.read { db in
            try Screenshot
                .filter(Column("textStatus") == Screenshot.TextStatus.pending.rawValue)
                .order(Column("takenAt"), Column("id"))
                .fetchAll(db)
        }
    }

    /// Removes the picture's file and its row.
    public func deleteScreenshot(id: Int64, fileManager: FileManager = .default) throws {
        try database.writer.write { db in
            guard let screenshot = try Screenshot.fetchOne(db, key: id) else { return }
            let file = storage.url(forRelativePath: screenshot.relativePath)
            if fileManager.fileExists(atPath: file.path) {
                try fileManager.removeItem(at: file)
            }
            _ = try screenshot.delete(db)
        }
    }
}
