// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// The one place that opens and closes the library: the database and session store behind the storage root.
/// Whoever depends on the store is told through `onChange`, so every consumer always sees the same one.
@MainActor
final class Library {
    private(set) var storage: StorageLocation
    private(set) var store: SessionStore?
    private var database: AppDatabase?

    /// Called with the new store after a library opens, and with nil just before one closes.
    var onChange: (SessionStore?) -> Void = { _ in }

    init(root: URL) {
        storage = StorageLocation(root: root)
    }

    /// Opens the library at `root`. When that fails the library stays unavailable and `store` is nil.
    func open(at root: URL) {
        storage = StorageLocation(root: root)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let database = try AppDatabase(url: storage.databaseURL)
            self.database = database
            store = SessionStore(database: database, storage: storage)
        } catch {
            AppLog.app.error("could not open the storage location: \(String(describing: error), privacy: .public)")
            database = nil
            store = nil
        }
        onChange(store)
    }

    /// Closes every database connection so the files can be moved.
    func close() throws {
        onChange(nil)
        let database = database
        self.database = nil
        store = nil
        try database?.close()
    }
}
