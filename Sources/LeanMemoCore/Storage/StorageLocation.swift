// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum StorageError: Error, Equatable, Sendable {
    case destinationNotEmpty
    case destinationInsideSource
    case sameLocation
    case moveFailed(item: String, alreadyMoved: [String], reason: String)
}

/// The user-chosen root folder that holds the database and all recordings.
public struct StorageLocation: Sendable, Equatable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Lean Memo", directoryHint: .isDirectory)
    }

    static let databaseName = "Lean Memo.sqlite"
    static let sessionsName = "Sessions"
    static let screenshotsName = "Screenshots"
    private static let movableItems = [databaseName, databaseName + "-wal", databaseName + "-shm", sessionsName, screenshotsName]

    public var databaseURL: URL { root.appending(path: Self.databaseName) }
    public var sessionsDirectory: URL { root.appending(path: Self.sessionsName, directoryHint: .isDirectory) }

    public func url(forRelativePath path: String) -> URL {
        root.appending(path: path)
    }

    /// Creates the folder for a new session and returns its path relative to the root.
    public func makeSessionFolder(startedAt: Date, title: String, calendar: Calendar, fileManager: FileManager) throws -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: startedAt)
        let month = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
        let base = String(format: "%04d-%02d-%02d %02d.%02d ", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
            + Self.sanitize(title)
        let monthDirectory = sessionsDirectory.appending(path: month, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: monthDirectory, withIntermediateDirectories: true)
        var attempt = 1
        while true {
            let name = attempt == 1 ? base : "\(base) \(attempt)"
            do {
                try fileManager.createDirectory(at: monthDirectory.appending(path: name, directoryHint: .isDirectory), withIntermediateDirectories: false)
                return "\(Self.sessionsName)/\(month)/\(name)"
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                attempt += 1
            }
        }
    }

    static func sanitize(_ title: String) -> String {
        var cleaned = String.UnicodeScalarView()
        for scalar in title.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                cleaned.append(" ")
            } else if scalar != "/", scalar != ":", !CharacterSet.controlCharacters.contains(scalar) {
                cleaned.append(scalar)
            }
        }
        let collapsed = String(cleaned).split(separator: " ").joined(separator: " ")
        let undotted = String(collapsed.drop(while: { $0 == "." || $0 == " " }))
        let capped = String(undotted.prefix(60)).trimmingCharacters(in: .whitespaces)
        return capped.isEmpty ? "Recording" : capped
    }

    /// True when the folder would be synced off the Mac by iCloud Drive or another cloud provider.
    public static func isCloudSynced(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let library = home.resolvingSymlinksInPath().appending(path: "Library", directoryHint: .isDirectory)
        let syncedRoots = ["Mobile Documents", "CloudStorage"].map { library.appending(path: $0).path }
        if syncedRoots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            return true
        }
        return (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
    }

    /// Moves the database files and the Sessions and Screenshots folders to an empty or new root. The database must be closed.
    /// If a move fails, everything already moved goes back, so the source stays complete. `moveFailed` lists
    /// only the items that could not be moved back and are left at the destination.
    public static func moveContents(from source: StorageLocation, to destination: StorageLocation, fileManager: FileManager) throws {
        let sourcePath = source.root.resolvingSymlinksInPath().path
        let destinationPath = destination.root.resolvingSymlinksInPath().path
        guard sourcePath != destinationPath else { throw StorageError.sameLocation }
        guard !destinationPath.hasPrefix(sourcePath + "/") else { throw StorageError.destinationInsideSource }
        for item in movableItems where fileManager.fileExists(atPath: destination.root.appending(path: item).path) {
            throw StorageError.destinationNotEmpty
        }
        try fileManager.createDirectory(at: destination.root, withIntermediateDirectories: true)
        var moved: [String] = []
        for item in movableItems where fileManager.fileExists(atPath: source.root.appending(path: item).path) {
            do {
                try fileManager.moveItem(at: source.root.appending(path: item), to: destination.root.appending(path: item))
                moved.append(item)
            } catch {
                // A move across volumes copies first, so a failed one can leave a partial copy of this item.
                try? fileManager.removeItem(at: destination.root.appending(path: item))
                var stranded: [String] = []
                for movedItem in moved.reversed() {
                    do {
                        try fileManager.moveItem(at: destination.root.appending(path: movedItem), to: source.root.appending(path: movedItem))
                    } catch {
                        stranded.append(movedItem)
                    }
                }
                throw StorageError.moveFailed(item: item, alreadyMoved: stranded.reversed(), reason: error.localizedDescription)
            }
        }
    }
}
