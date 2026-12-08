// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoUI
import Observation

/// What the Storage pane shows and does: the measured sizes, the clean-up that is being prepared, and its result.
/// All file-system and database work runs off the main thread, and a measurement nobody waits for any more is cancelled.
@MainActor @Observable
final class StorageModel {
    private(set) var usage: StorageUsage?
    private(set) var isMeasuring = false
    private(set) var age = CleanUp.Age.days90
    private(set) var preview: CleanUp.Preview?
    private(set) var isCleaning = false
    private(set) var outcome: CleanUp.Outcome?

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var measuredRoot: URL?
    @ObservationIgnored private var pending: CleanUp?
    @ObservationIgnored private var measurement: Task<Void, Never>?
    @ObservationIgnored private var preparation: Task<Void, Never>?

    init(library: Library, now: @escaping () -> Date = Date.init) {
        self.library = library
        self.now = now
    }

    func state(retention: AudioRetention) -> StoragePaneState {
        StoragePaneState(
            usage: usage, isMeasuring: isMeasuring, retention: retention, age: age, preview: preview, isCleaning: isCleaning, outcome: outcome)
    }

    /// The pane is shown: the sizes and the clean-up are worked out afresh.
    func appeared() {
        outcome = nil
        refresh()
    }

    /// The pane is gone: work nobody waits for is stopped.
    func disappeared() {
        measurement?.cancel()
        preparation?.cancel()
        isMeasuring = false
    }

    func setAge(_ age: CleanUp.Age) {
        guard age != self.age else { return }
        self.age = age
        outcome = nil
        prepare()
    }

    func cleanUp(_ scope: CleanUp.Scope) {
        guard let cleanUp = pending, !isCleaning else { return }
        isCleaning = true
        outcome = nil
        Task {
            let outcome = await Self.run(cleanUp, scope: scope)
            AppLog.app.info("clean-up: \(outcome.cleaned, privacy: .public) done, \(outcome.failed, privacy: .public) failed")
            self.outcome = outcome
            isCleaning = false
            refresh()
        }
    }

    private func refresh() {
        measure()
        prepare()
    }

    private func measure() {
        let root = library.storage.root
        if measuredRoot != root {
            usage = nil
            measuredRoot = root
        }
        measurement?.cancel()
        isMeasuring = true
        measurement = Task {
            do {
                let measured = try await Self.measure(root)
                guard !Task.isCancelled else { return }
                usage = measured
            } catch is CancellationError {
                return
            } catch {
                AppLog.app.error("measuring the storage failed: \(String(describing: error), privacy: .public)")
            }
            isMeasuring = false
        }
    }

    private func prepare() {
        preparation?.cancel()
        preview = nil
        pending = nil
        guard let store = library.store else {
            preview = CleanUp.Preview(count: 0, audioBytes: 0, screenshotBytes: 0)
            return
        }
        let (age, date) = (age, now())
        preparation = Task {
            do {
                let prepared = try await Self.prepare(store, age: age, now: date)
                guard !Task.isCancelled else { return }
                pending = prepared.cleanUp
                preview = prepared.preview
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.app.error("preparing the clean-up failed: \(String(describing: error), privacy: .public)")
                preview = CleanUp.Preview(count: 0, audioBytes: 0, screenshotBytes: 0)
            }
        }
    }

    @concurrent private static func measure(_ root: URL) async throws -> StorageUsage {
        try StorageUsage.measure(at: root)
    }

    @concurrent private static func prepare(_ store: SessionStore, age: CleanUp.Age, now: Date) async throws -> (cleanUp: CleanUp, preview: CleanUp.Preview) {
        let cleanUp = try CleanUp(store: store, olderThan: age, now: now)
        return (cleanUp, cleanUp.preview())
    }

    @concurrent private static func run(_ cleanUp: CleanUp, scope: CleanUp.Scope) async -> CleanUp.Outcome {
        cleanUp.run(scope: scope)
    }
}
