// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import Observation

/// Takes screenshots by itself while a recording runs, as the settings ask: one when the recording starts, and others at an
/// interval or when the screen changes. It samples the screen every few seconds and lets `ScreenshotSampling` decide. Nothing
/// is taken while no recording runs, while it is paused or while the person has put automatic screenshots on hold.
@MainActor @Observable
public final class AutomaticScreenshots {
    /// How long after the recording starts the first screenshot is taken, so the meeting window is up.
    public static let startDelay: Duration = .seconds(2)

    private struct Run {
        var session: Session
        var sampling: ScreenshotSampling
        var isPaused = false
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let screenshots: ScreenshotService
    @ObservationIgnored private let capturer: any ScreenCapturing
    @ObservationIgnored private let pointer: @MainActor () -> CGPoint
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let setPermissionMissing: @MainActor (Bool) -> Void
    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The person has paused automatic screenshots for the recording that is running. It ends with the recording.
    public private(set) var isOnHold = false

    /// - Parameters:
    ///   - pointer: Where the pointer is, which decides the display, as for a screenshot the person takes.
    ///   - setPermissionMissing: Called with true when a screenshot is due but Screen Recording is not allowed, and with false
    ///     when one has been taken.
    ///   - sleep: Waits; tests replace it.
    public init(
        settings: AppSettings, screenshots: ScreenshotService, capturer: any ScreenCapturing, pointer: @escaping @MainActor () -> CGPoint,
        now: @escaping @MainActor () -> Date, setPermissionMissing: @escaping @MainActor (Bool) -> Void,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.settings = settings
        self.screenshots = screenshots
        self.capturer = capturer
        self.pointer = pointer
        self.now = now
        self.setPermissionMissing = setPermissionMissing
        self.sleep = sleep
    }

    // MARK: Recording

    public func recordingStarted(_ session: Session) {
        guard session.id != nil else { return }
        stopLoop()
        isOnHold = false
        run = Run(session: session, sampling: ScreenshotSampling(startedAt: session.startedAt))
        task = Task { [weak self, sleep] in
            do {
                try await sleep(Self.startDelay)
                await self?.takeStartScreenshot()
                while !Task.isCancelled {
                    try await sleep(ScreenshotSampling.sampleInterval)
                    await self?.sample()
                }
            } catch {
                return
            }
        }
    }

    public func recordingPaused() {
        guard run != nil else { return }
        change { $0.run?.isPaused = true }
    }

    public func recordingResumed() {
        guard run != nil else { return }
        change { $0.run?.isPaused = false }
    }

    public func recordingEnded() {
        stopLoop()
        isOnHold = false
        run = nil
    }

    /// Puts automatic screenshots on hold for the recording that is running, or ends the hold. Does nothing when no recording runs.
    public func setOnHold(_ onHold: Bool) {
        guard run != nil, onHold != isOnHold else { return }
        change { $0.isOnHold = onHold }
    }

    /// A screenshot the person took: it counts as the last screenshot of the recording.
    public func screenshotTaken(_ screenshot: Screenshot) {
        guard let run, screenshot.sessionID == run.session.id else { return }
        let current = generation
        Task { [self] in
            let sample = try? await capturer.sample(displayAt: pointer())
            guard generation == current else { return }
            self.run?.sampling.handle(.screenshotTaken(sample: sample, at: screenshot.takenAt, isAutomatic: false), options: options)
        }
    }

    /// Nothing is taken while the recording is paused or the hold is on. `ScreenshotSampling` hears of it when that begins and ends.
    private var isIdle: Bool {
        guard let run else { return true }
        return run.isPaused || isOnHold
    }

    private func change(_ update: (AutomaticScreenshots) -> Void) {
        let wasIdle = isIdle
        update(self)
        let isIdleNow = isIdle
        guard wasIdle != isIdleNow else { return }
        run?.sampling.handle(isIdleNow ? .paused : .resumed, options: options)
    }

    private func stopLoop() {
        task?.cancel()
        task = nil
        generation += 1
    }

    private var options: ScreenshotSampling.Options {
        ScreenshotSampling.Options(interval: settings.screenshotInterval, onChange: settings.screenshotOnChange)
    }

    // MARK: Taking

    func takeStartScreenshot() async {
        let generation = generation
        guard let run, !isIdle, settings.screenshotAtStart else { return }
        await capture(.start, session: run.session, generation: generation)
    }

    /// One step of the loop: samples the screen and takes a screenshot when `ScreenshotSampling` says so.
    func sample() async {
        let generation = generation
        guard let run, !isIdle else { return }
        let options = options
        guard options.isOn, !run.sampling.isExhausted else {
            self.run?.sampling.handle(.sample(nil, at: now()), options: options)
            return
        }
        guard screenshots.isPermitted else {
            setPermissionMissing(true)
            self.run?.sampling.handle(.sample(nil, at: now()), options: options)
            return
        }
        let point = pointer()
        let sample: ScreenThumbnail?
        do {
            sample = try await capturer.sample(displayAt: point)
        } catch {
            AppLog.app.error("could not sample the screen: \(String(describing: error), privacy: .public)")
            sample = nil
        }
        guard generation == self.generation, let current = self.run, !isIdle else { return }
        guard case .capture(let origin) = self.run?.sampling.handle(.sample(sample, at: now()), options: options) else { return }
        await capture(origin, session: current.session, generation: generation, at: point)
    }

    private func capture(_ origin: Screenshot.Origin, session: Session, generation: Int, at point: CGPoint? = nil) async {
        guard let sessionID = session.id else { return }
        let point = point ?? pointer()
        guard screenshots.isPermitted else { return setPermissionMissing(true) }
        guard let screenshot = await screenshots.takeAutomatically(at: point, origin: origin, forSession: sessionID) else { return }
        setPermissionMissing(false)
        guard origin == .start, generation == self.generation else { return }
        let sample = try? await capturer.sample(displayAt: point)
        guard generation == self.generation else { return }
        run?.sampling.handle(.screenshotTaken(sample: sample, at: screenshot.takenAt, isAutomatic: true), options: options)
    }
}
