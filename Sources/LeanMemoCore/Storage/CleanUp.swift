// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A manual clean-up of old recordings: which ones, what it would free, and the deleting itself.
/// The work is file-system and database I/O, so call `preview` and `run` off the main thread.
public struct CleanUp: Sendable {
    public enum Scope: Sendable, Equatable {
        /// Remove the audio and screenshot files; the meetings, transcripts and notes stay.
        case filesOnly
        /// Remove the meetings with their transcripts, notes and files.
        case everything
    }

    /// How old a recording must be to be included.
    public enum Age: Sendable, Equatable, CaseIterable {
        case days7, days30, days90, year, all

        public var days: Int? {
            switch self {
            case .days7: 7
            case .days30: 30
            case .days90: 90
            case .year: 365
            case .all: nil
            }
        }

        /// Recordings that ended before this moment are older; nil includes every recording.
        public func cutoff(now: Date) -> Date? {
            days.map { now.addingTimeInterval(-Double($0) * 86_400) }
        }
    }

    public struct Preview: Sendable, Equatable {
        public var count: Int
        public var audioBytes: Int64
        public var screenshotBytes: Int64

        public init(count: Int, audioBytes: Int64, screenshotBytes: Int64) {
            self.count = count
            self.audioBytes = audioBytes
            self.screenshotBytes = screenshotBytes
        }
    }

    public struct Outcome: Sendable, Equatable {
        public var cleaned = 0
        public var failed = 0
        public var freedBytes: Int64 = 0

        public init(cleaned: Int = 0, failed: Int = 0, freedBytes: Int64 = 0) {
            self.cleaned = cleaned
            self.failed = failed
            self.freedBytes = freedBytes
        }
    }

    private let store: SessionStore
    /// The recordings this clean-up covers, oldest first. A recording in progress is never among them.
    public let candidates: [Session]

    public init(store: SessionStore, olderThan age: Age, now: Date) throws {
        self.store = store
        candidates = try store.candidates(olderThan: age, now: now)
    }

    /// What `run(scope: .filesOnly)` would free, taken from the recordings' folders.
    public func preview(fileManager: FileManager = .default) -> Preview {
        var preview = Preview(count: candidates.count, audioBytes: 0, screenshotBytes: 0)
        for session in candidates {
            if let audioFile = session.audioFile {
                preview.audioBytes += StorageUsage.allocatedBytes(ofFileAt: folder(of: session).appending(path: audioFile))
            }
            preview.screenshotBytes += (try? screenshots(in: session, fileManager: fileManager))?.reduce(0) { $0 + $1.allocatedBytes } ?? 0
        }
        return preview
    }

    /// Cleans every candidate and carries on past the ones that fail. After `.everything` the database is compacted once.
    public func run(scope: Scope, fileManager: FileManager = .default) -> Outcome {
        var outcome = Outcome()
        for session in candidates {
            guard let id = session.id else { continue }
            do {
                switch scope {
                case .filesOnly: try removeFiles(of: session, id: id, freed: &outcome.freedBytes, fileManager: fileManager)
                case .everything: try removeEverything(of: session, id: id, freed: &outcome.freedBytes, fileManager: fileManager)
                }
                outcome.cleaned += 1
            } catch {
                outcome.failed += 1
                let reason = error as NSError
                AppLog.app.error("clean-up of recording \(id, privacy: .public) failed: \(reason.domain, privacy: .public) \(reason.code, privacy: .public)")
            }
        }
        if scope == .everything, outcome.cleaned > 0 {
            do {
                try store.database.writer.vacuum()
            } catch {
                AppLog.app.error("compacting the database failed: \(String(describing: error), privacy: .public)")
            }
        }
        return outcome
    }

    private func removeFiles(of session: Session, id: Int64, freed: inout Int64, fileManager: FileManager) throws {
        for screenshot in try screenshots(in: session, fileManager: fileManager) {
            try fileManager.removeItem(at: screenshot.url)
            freed += screenshot.allocatedBytes
        }
        let audioBytes = session.audioFile.map { StorageUsage.allocatedBytes(ofFileAt: folder(of: session).appending(path: $0)) } ?? 0
        try store.removeAudio(for: id, fileManager: fileManager)
        freed += audioBytes
    }

    private func removeEverything(of session: Session, id: Int64, freed: inout Int64, fileManager: FileManager) throws {
        var folderBytes: Int64 = 0
        if fileManager.fileExists(atPath: folder(of: session).path) {
            try StorageUsage.forEachFile(in: folder(of: session), fileManager: fileManager) { folderBytes += $0.allocatedBytes }
        }
        try store.deleteSession(id: id, fileManager: fileManager)
        freed += folderBytes
    }

    private func folder(of session: Session) -> URL {
        store.storage.url(forRelativePath: session.folderPath)
    }

    private func screenshots(in session: Session, fileManager: FileManager) throws -> [StorageUsage.FileEntry] {
        let folder = folder(of: session)
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        var found: [StorageUsage.FileEntry] = []
        try StorageUsage.forEachFile(in: folder, fileManager: fileManager) { file in
            if StorageUsage.screenshotExtensions.contains(file.url.pathExtension.lowercased()) { found.append(file) }
        }
        return found
    }
}
