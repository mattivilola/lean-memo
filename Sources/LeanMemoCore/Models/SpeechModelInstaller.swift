// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Observation

/// Runs the speech model download and keeps what the person sees: whether the model is installed, how far a download
/// has come and why the last one failed.
@MainActor @Observable
public final class SpeechModelInstaller {
    public enum Status: Equatable, Sendable {
        case notInstalled
        /// A download was cancelled or interrupted; `bytes` are on disk.
        case partial(bytes: Int64)
        case downloading(bytes: Int64)
        case installed
    }

    public enum Failure: Equatable, Sendable {
        case noConnection
        /// The download was not the announced file. The next attempt starts from zero.
        case checksum
        case notEnoughSpace(neededBytes: Int64)
        case other
    }

    public private(set) var status: Status
    /// Why the last attempt failed. Cleared when a download starts.
    public private(set) var failure: Failure?

    /// Called after a download finishes and the model is installed.
    @ObservationIgnored public var onInstalled: () -> Void = {}

    @ObservationIgnored private let store: SpeechModelStore
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(store: SpeechModelStore) {
        self.store = store
        status = Self.status(of: store.state)
    }

    public var displayName: String { store.catalog.displayName }
    public var totalBytes: Int64 { store.catalog.totalBytes }

    /// Starts the download, or continues one that was cancelled.
    public func download() {
        guard task == nil, status != .installed else { return }
        failure = nil
        status = .downloading(bytes: Self.bytes(of: store.state))
        task = Task { [weak self, store] in
            var failure: Failure?
            do {
                try await store.install { bytes in
                    Task { @MainActor in self?.downloaded(bytes) }
                }
            } catch is CancellationError {
                failure = nil
            } catch {
                AppLog.app.error("the speech model download failed: \(String(describing: error), privacy: .public)")
                failure = Self.failure(for: error)
            }
            self?.finish(failure: failure)
        }
    }

    /// Stops a download and keeps what is downloaded.
    public func cancel() {
        task?.cancel()
    }

    /// Removes the model, so new recordings wait until it is downloaded again.
    public func delete() {
        guard task == nil else { return }
        failure = nil
        do {
            try store.delete()
        } catch {
            AppLog.app.error("deleting the speech model failed: \(String(describing: error), privacy: .public)")
        }
        status = Self.status(of: store.state)
    }

    private func downloaded(_ bytes: Int64) {
        if case .downloading(let current) = status, bytes > current { status = .downloading(bytes: bytes) }
    }

    private func finish(failure: Failure?) {
        task = nil
        self.failure = failure
        status = Self.status(of: store.state)
        if status == .installed { onInstalled() }
    }

    private static func status(of state: SpeechModelStore.State) -> Status {
        switch state {
        case .notInstalled: .notInstalled
        case .partial(let bytes): .partial(bytes: bytes)
        case .installed: .installed
        }
    }

    private static func bytes(of state: SpeechModelStore.State) -> Int64 {
        if case .partial(let bytes) = state { bytes } else { 0 }
    }

    private static func failure(for error: any Error) -> Failure {
        switch error {
        case SpeechModelError.notEnoughSpace(let needed): .notEnoughSpace(neededBytes: needed)
        case DownloadError.checksumMismatch, DownloadError.wrongSize: .checksum
        case is URLError: .noConnection
        default: .other
        }
    }
}
