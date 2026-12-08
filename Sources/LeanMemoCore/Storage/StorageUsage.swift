// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum StorageUsageError: Error, Equatable, Sendable {
    case folderUnreadable
    case volumeUnavailable
}

/// How much disk space Lean Memo's data folder takes, by kind, and how full the disk it lives on is.
public struct StorageUsage: Sendable, Equatable {
    /// The disk counts as nearly full below this much free space (2 GB, as the system formats sizes).
    public static let lowFreeSpaceBytes: Int64 = 2_000_000_000

    static let audioExtensions: Set<String> = ["m4a"]
    static let screenshotExtensions: Set<String> = ["heic", "jpg", "jpeg", "png"]

    public var audioBytes: Int64
    public var screenshotBytes: Int64
    /// The database file and its write-ahead-log companions: the meeting list, transcripts and notes.
    public var databaseBytes: Int64
    public var otherBytes: Int64
    public var volumeFreeBytes: Int64
    public var volumeTotalBytes: Int64
    public var volumeName: String

    public init(
        audioBytes: Int64, screenshotBytes: Int64, databaseBytes: Int64, otherBytes: Int64,
        volumeFreeBytes: Int64, volumeTotalBytes: Int64, volumeName: String
    ) {
        self.audioBytes = audioBytes
        self.screenshotBytes = screenshotBytes
        self.databaseBytes = databaseBytes
        self.otherBytes = otherBytes
        self.volumeFreeBytes = volumeFreeBytes
        self.volumeTotalBytes = volumeTotalBytes
        self.volumeName = volumeName
    }

    /// Everything in the data folder.
    public var totalBytes: Int64 { audioBytes + screenshotBytes + databaseBytes + otherBytes }

    public var isLowOnSpace: Bool { volumeFreeBytes < Self.lowFreeSpaceBytes }

    /// Walks the data folder once and sums allocated sizes by kind. Symbolic links are not followed and hidden files count.
    /// Meant to run off the main thread; it stops early with `CancellationError` when the calling task is cancelled.
    public static func measure(at root: URL, fileManager: FileManager = .default) throws -> StorageUsage {
        let root = root.resolvingSymlinksInPath()
        let databaseNames = Set([StorageLocation.databaseName, StorageLocation.databaseName + "-wal", StorageLocation.databaseName + "-shm"])
        var usage = StorageUsage(
            audioBytes: 0, screenshotBytes: 0, databaseBytes: 0, otherBytes: 0, volumeFreeBytes: 0, volumeTotalBytes: 0, volumeName: "")
        try forEachFile(in: root, fileManager: fileManager) { file in
            try Task.checkCancellation()
            let name = file.url.lastPathComponent
            let pathExtension = file.url.pathExtension.lowercased()
            if file.level == 1, databaseNames.contains(name) {
                usage.databaseBytes += file.allocatedBytes
            } else if audioExtensions.contains(pathExtension) {
                usage.audioBytes += file.allocatedBytes
            } else if screenshotExtensions.contains(pathExtension) {
                usage.screenshotBytes += file.allocatedBytes
            } else {
                usage.otherBytes += file.allocatedBytes
            }
        }
        let volume = try root.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey, .volumeLocalizedNameKey,
        ])
        guard let free = volume.volumeAvailableCapacityForImportantUsage, let total = volume.volumeTotalCapacity,
              let name = volume.volumeLocalizedName else { throw StorageUsageError.volumeUnavailable }
        usage.volumeFreeBytes = free
        usage.volumeTotalBytes = Int64(total)
        usage.volumeName = name
        return usage
    }

    struct FileEntry {
        let url: URL
        /// 1 for the folder's own children.
        let level: Int
        let allocatedBytes: Int64
    }

    /// Calls `body` for every regular file below `root`, hidden ones included. Symbolic links are skipped, not followed.
    static func forEachFile(in root: URL, fileManager: FileManager, _ body: (FileEntry) throws -> Void) throws {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey]
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { throw StorageUsageError.folderUnreadable }
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true, values.isRegularFile == true else { continue }
            try body(FileEntry(url: url, level: enumerator.level, allocatedBytes: Int64(values.totalFileAllocatedSize ?? 0)))
        }
    }

    /// The allocated size of one file; zero when it does not exist.
    static func allocatedBytes(ofFileAt url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
    }
}
