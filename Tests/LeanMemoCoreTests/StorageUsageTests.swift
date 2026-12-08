// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct StorageUsageTests {
    private let fileManager = FileManager.default

    @discardableResult
    private func write(_ relativePath: String, bytes: Int, in root: URL) throws -> URL {
        let url = root.appending(path: relativePath)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func allocated(_ url: URL) -> Int64 {
        StorageUsage.allocatedBytes(ofFileAt: url)
    }

    @Test func sortsFilesIntoKindsAndAddsUpAllocatedSizes() throws {
        try withTemporaryDirectory { root in
            let audio = [
                try write("Sessions/2026-12/a/audio.m4a", bytes: 50_000, in: root),
                try write("Sessions/2026-12/b/AUDIO.M4A", bytes: 9_000, in: root),
            ]
            let screenshots = [
                try write("Sessions/2026-12/a/shot.heic", bytes: 6_000, in: root),
                try write("Sessions/2026-12/a/screens/one.jpg", bytes: 6_000, in: root),
                try write("Sessions/2026-12/a/screens/two.JPEG", bytes: 6_000, in: root),
                try write("Sessions/2026-12/a/screens/three.png", bytes: 6_000, in: root),
            ]
            let database = [
                try write("Lean Memo.sqlite", bytes: 20_000, in: root),
                try write("Lean Memo.sqlite-wal", bytes: 5_000, in: root),
                try write("Lean Memo.sqlite-shm", bytes: 1_000, in: root),
            ]
            let other = [
                try write("Sessions/2026-12/a/notes.txt", bytes: 300, in: root),
                try write(".hidden", bytes: 300, in: root),
                try write("Sessions/Lean Memo.sqlite", bytes: 300, in: root),
            ]
            let usage = try StorageUsage.measure(at: root)
            #expect(usage.audioBytes == audio.map(allocated).reduce(0, +))
            #expect(usage.screenshotBytes == screenshots.map(allocated).reduce(0, +))
            #expect(usage.databaseBytes == database.map(allocated).reduce(0, +))
            #expect(usage.otherBytes == other.map(allocated).reduce(0, +))
            #expect(usage.totalBytes == usage.audioBytes + usage.screenshotBytes + usage.databaseBytes + usage.otherBytes)
            #expect(usage.audioBytes >= 59_000)
        }
    }

    @Test func symbolicLinksAreNotFollowed() throws {
        try withTemporaryDirectory { root in
            try withTemporaryDirectory { elsewhere in
                try write("big.m4a", bytes: 100_000, in: elsewhere)
                try write("folder/big.png", bytes: 100_000, in: elsewhere)
                try write("kept.m4a", bytes: 1_000, in: root)
                try fileManager.createSymbolicLink(at: root.appending(path: "link.m4a"), withDestinationURL: elsewhere.appending(path: "big.m4a"))
                try fileManager.createSymbolicLink(at: root.appending(path: "linked-folder"), withDestinationURL: elsewhere.appending(path: "folder"))
                let usage = try StorageUsage.measure(at: root)
                #expect(usage.audioBytes == allocated(root.appending(path: "kept.m4a")))
                #expect(usage.screenshotBytes == 0)
                #expect(usage.otherBytes == 0)
            }
        }
    }

    @Test func aFolderThatIsItselfALinkIsMeasured() throws {
        try withTemporaryDirectory { target in
            try withTemporaryDirectory { holder in
                try write("a.m4a", bytes: 1_000, in: target)
                let link = holder.appending(path: "library")
                try fileManager.createSymbolicLink(at: link, withDestinationURL: target)
                #expect(try StorageUsage.measure(at: link).audioBytes == allocated(target.appending(path: "a.m4a")))
            }
        }
    }

    @Test func anEmptyFolderIsZero() throws {
        try withTemporaryDirectory { root in
            let usage = try StorageUsage.measure(at: root)
            #expect(usage.totalBytes == 0)
        }
    }

    @Test func reportsTheVolume() throws {
        try withTemporaryDirectory { root in
            let usage = try StorageUsage.measure(at: root)
            #expect(usage.volumeTotalBytes > 0)
            #expect(usage.volumeFreeBytes > 0)
            #expect(usage.volumeFreeBytes <= usage.volumeTotalBytes)
            #expect(!usage.volumeName.isEmpty)
        }
    }

    @Test func aMissingFolderThrows() throws {
        try withTemporaryDirectory { root in
            _ = #expect(throws: (any Error).self) { try StorageUsage.measure(at: root.appending(path: "missing")) }
        }
    }

    @Test func lowSpaceBeginsBelowTwoGigabytes() {
        func usage(free: Int64) -> StorageUsage {
            StorageUsage(
                audioBytes: 0, screenshotBytes: 0, databaseBytes: 0, otherBytes: 0, volumeFreeBytes: free, volumeTotalBytes: 500_000_000_000,
                volumeName: "Macintosh HD")
        }
        #expect(usage(free: 1_999_999_999).isLowOnSpace)
        #expect(!usage(free: 2_000_000_000).isLowOnSpace)
    }

    @Test func aCancelledMeasurementStops() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? fileManager.removeItem(at: root) }
        try write("a.m4a", bytes: 1_000, in: root)
        let task = Task { () throws -> StorageUsage in
            while !Task.isCancelled { await Task.yield() }
            return try StorageUsage.measure(at: root)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
