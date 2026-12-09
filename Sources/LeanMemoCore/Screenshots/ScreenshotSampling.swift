// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Decides when Lean Memo takes a screenshot by itself during one recording, from small samples of the screen. It knows nothing
/// about the system: the caller gives it the time and the latest sample, and takes the screenshot when it says so.
public struct ScreenshotSampling: Equatable, Sendable {
    /// What the person has switched on.
    public struct Options: Equatable, Sendable {
        public var interval: ScreenshotInterval
        public var onChange: Bool

        public init(interval: ScreenshotInterval, onChange: Bool) {
            self.interval = interval
            self.onChange = onChange
        }

        public var isOn: Bool { interval != .off || onChange }
    }

    public enum Event: Equatable, Sendable {
        /// The latest sample of the screen; nil when no sample could be taken or none was wanted.
        case sample(ScreenThumbnail?, at: Date)
        /// A screenshot was taken that this machine did not ask for: the person's own, or the one at the start. `sample` shows the
        /// screen as it was then, when known.
        case screenshotTaken(sample: ScreenThumbnail?, at: Date, isAutomatic: Bool)
        case paused
        case resumed
    }

    /// Take a screenshot now, and say why.
    public enum Effect: Equatable, Sendable {
        case capture(Screenshot.Origin)
    }

    /// How often the screen is sampled while an option is on.
    public static let sampleInterval: Duration = .seconds(5)
    /// The least time between two automatic screenshots.
    public static let minimumGap: TimeInterval = 20
    /// The most automatic screenshots of one recording; after that the options stop.
    public static let maximumAutomatic = 240

    private var isPaused = false
    private var previous: ScreenThumbnail?
    /// The screen in the last screenshot of this recording, or in the first sample while there is no screenshot yet.
    private var reference: ScreenThumbnail?
    private var hasScreenshot = false
    private var lastScreenshotAt: Date
    private var lastAutomaticAt: Date?
    private var automaticCount = 0

    /// True once the recording has had the most automatic screenshots; there is no point in sampling the screen then.
    public var isExhausted: Bool { automaticCount >= Self.maximumAutomatic }

    /// `startedAt` is when the recording began; the interval is counted from it until the first screenshot.
    public init(startedAt: Date) {
        lastScreenshotAt = startedAt
    }

    @discardableResult
    public mutating func handle(_ event: Event, options: Options) -> Effect? {
        switch event {
        case .paused:
            isPaused = true
            previous = nil
            return nil
        case .resumed:
            isPaused = false
            previous = nil
            return nil
        case .screenshotTaken(let sample, let date, let isAutomatic):
            record(sample, at: date, isAutomatic: isAutomatic)
            return nil
        case .sample(let sample, let date):
            return handle(sample: sample, at: date, options: options)
        }
    }

    private mutating func handle(sample: ScreenThumbnail?, at date: Date, options: Options) -> Effect? {
        let before = previous
        previous = isPaused || !options.isOn ? nil : sample
        guard !isPaused, options.isOn, let sample, !isExhausted else { return nil }
        guard let reference else {
            self.reference = sample
            return !hasScreenshot && timedIsDue(at: date, options: options, sample: sample) ? take(.timed, sample, at: date) : nil
        }
        let canTake = lastAutomaticAt.map { date.timeIntervalSince($0) >= Self.minimumGap } ?? true
        if options.onChange, sample.hasChanged(from: reference), let before, sample.looksSame(as: before) {
            return canTake ? take(.change, sample, at: date) : nil
        }
        return canTake && timedIsDue(at: date, options: options, sample: sample) ? take(.timed, sample, at: date) : nil
    }

    /// The interval has passed since the last screenshot, and the screen is not the same as in it.
    private func timedIsDue(at date: Date, options: Options, sample: ScreenThumbnail) -> Bool {
        guard let interval = options.interval.duration, date.timeIntervalSince(lastScreenshotAt) >= interval else { return false }
        guard hasScreenshot, let reference else { return true }
        return !sample.looksSame(as: reference)
    }

    private mutating func take(_ origin: Screenshot.Origin, _ sample: ScreenThumbnail, at date: Date) -> Effect {
        record(sample, at: date, isAutomatic: true)
        return .capture(origin)
    }

    private mutating func record(_ sample: ScreenThumbnail?, at date: Date, isAutomatic: Bool) {
        reference = sample
        hasScreenshot = true
        lastScreenshotAt = date
        if isAutomatic {
            lastAutomaticAt = date
            automaticCount += 1
        }
    }
}
