// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation

/// Takes screenshots by itself while a recording runs, as the settings ask: one when the recording starts, and others at an
/// interval or when the screen changes. It samples the screen every few seconds and lets `ScreenshotSampling` decide. Nothing
/// is taken while no recording runs or while it is paused.
@MainActor
public final class AutomaticScreenshots {
    /// How long after the recording starts the first screenshot is taken, so the meeting window is up.
    public static let startDelay: Duration = .seconds(2)

    private struct Run {
        var session: Session
        var sampling: ScreenshotSampling
        var isPaused = false
    }

    private let settings: AppSettings
    private let screenshots: ScreenshotService
    private let capturer: any ScreenCapturing
    private let pointer: @MainActor () -> CGPoint
    private let now: @MainActor () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let setPermissionMissing: @MainActor (Bool) -> Void
    private var run: Run?
    private var generation = 0
    private var task: Task<Void, Never>?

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
        run?.isPaused = true
        run?.sampling.handle(.paused, options: options)
    }

    public func recordingResumed() {
        guard run != nil else { return }
        run?.isPaused = false
        run?.sampling.handle(.resumed, options: options)
    }

    public func recordingEnded() {
        stopLoop()
        run = nil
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
        guard let run, !run.isPaused, settings.screenshotAtStart else { return }
        await capture(.start, session: run.session, generation: generation)
    }

    /// One step of the loop: samples the screen and takes a screenshot when `ScreenshotSampling` says so.
    func sample() async {
        let generation = generation
        guard let run, !run.isPaused else { return }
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
        guard generation == self.generation, let current = self.run, !current.isPaused else { return }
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
