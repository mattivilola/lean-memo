// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Where the worker finds the two model files.
public struct SpeechModelURLs: Sendable, Equatable {
    public var recognition: URL
    public var voiceActivity: URL

    public init(recognition: URL, voiceActivity: URL) {
        self.recognition = recognition
        self.voiceActivity = voiceActivity
    }
}

public enum SpeechModelError: Error, Equatable, Sendable {
    /// The volume cannot hold the rest of the download. `neededBytes` includes the space kept free.
    case notEnoughSpace(neededBytes: Int64)
}

/// The speech model on disk: whether it is installed, how to download it and how to remove it.
public struct SpeechModelStore: Sendable {
    public enum State: Equatable, Sendable {
        case notInstalled
        /// Some of the files are downloaded; `bytes` counts the finished files and the partial downloads.
        case partial(bytes: Int64)
        /// Both files are there with their exact sizes.
        case installed
    }

    /// Space that stays free on the volume once the download is done.
    static let reservedBytes: Int64 = 200 * 1_024 * 1_024

    public let catalog: SpeechModelCatalog
    public let directory: URL
    private let client: AllowListedHTTPClient
    private let freeSpace: @Sendable (URL) -> Int64?

    public init(
        catalog: SpeechModelCatalog = .standard, directory: URL, client: AllowListedHTTPClient = AllowListedHTTPClient(),
        freeSpace: @escaping @Sendable (URL) -> Int64? = SpeechModelStore.volumeFreeSpace
    ) {
        self.catalog = catalog
        self.directory = directory
        self.client = client
        self.freeSpace = freeSpace
    }

    public var state: State {
        let bytes = catalog.files.reduce(into: Int64(0)) { $0 += onDisk($1) }
        if bytes == catalog.totalBytes { return .installed }
        return bytes > 0 ? .partial(bytes: bytes) : .notInstalled
    }

    /// The files for a worker job, or nil unless the model is installed.
    public var urls: SpeechModelURLs? {
        guard state == .installed else { return nil }
        return SpeechModelURLs(recognition: url(of: catalog.recognition), voiceActivity: url(of: catalog.voiceActivity))
    }

    /// Downloads what is missing, the small file first. `progress` receives the bytes on disk for both files together.
    /// Cancelling keeps the partial download for the next call.
    public func install(progress: @Sendable (Int64) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let missing = catalog.totalBytes - catalog.files.reduce(0) { $0 + onDisk($1) }
        let needed = missing + Self.reservedBytes
        if missing > 0, let free = freeSpace(directory), free < needed { throw SpeechModelError.notEnoughSpace(neededBytes: needed) }
        var finished: Int64 = 0
        for file in catalog.files {
            let completed = finished
            if !isComplete(file) {
                try await client.download(file.url, to: url(of: file), expectedBytes: file.bytes, sha256: file.sha256) {
                    progress(completed + $0)
                }
            }
            finished += file.bytes
        }
        progress(finished)
    }

    /// Removes both files and any partial download.
    public func delete() throws {
        for file in catalog.files {
            for url in [url(of: file), partialURL(of: file)] where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    private func url(of file: SpeechModelCatalog.File) -> URL {
        directory.appending(path: file.name)
    }

    private func partialURL(of file: SpeechModelCatalog.File) -> URL {
        directory.appending(path: file.name + ".part")
    }

    private func isComplete(_ file: SpeechModelCatalog.File) -> Bool {
        size(of: url(of: file)) == file.bytes
    }

    /// Bytes of `file` on disk: all of it when finished, else what is downloaded so far.
    private func onDisk(_ file: SpeechModelCatalog.File) -> Int64 {
        isComplete(file) ? file.bytes : min(size(of: partialURL(of: file)), file.bytes)
    }

    private func size(of url: URL) -> Int64 {
        let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        return size?.int64Value ?? 0
    }

    public static func volumeFreeSpace(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
    }
}
