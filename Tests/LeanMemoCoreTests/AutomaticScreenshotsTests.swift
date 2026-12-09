// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import LeanMemoCore

/// Waits as asked: the first `immediate` waits end at once, later ones last until the task is cancelled. Records the lengths asked for.
private final class FakeSleeper: Sendable {
    private let state = Mutex((durations: [Duration](), immediate: 0))

    init(immediate: Int) {
        state.withLock { $0.immediate = immediate }
    }

    var durations: [Duration] { state.withLock { $0.durations } }

    func sleep(_ duration: Duration) async throws {
        let isImmediate = state.withLock { state -> Bool in
            state.durations.append(duration)
            return state.durations.count <= state.immediate
        }
        if !isImmediate { try await Task.sleep(for: .seconds(3_600)) }
    }
}

@MainActor
private final class Harness {
    let root: URL
    let store: SessionStore
    let capturer = FakeScreenCapturer()
    let recognizer = FakeTextRecognizer()
    let settings: AppSettings
    private let defaultsName = "LeanMemoTests-\(UUID().uuidString)"
    var isPaused = false
    var clock = date(0)
    var session: Session?
    private(set) var events: [ScreenshotEvent] = []
    private(set) var permissionMissing: [Bool] = []
    private(set) var service: ScreenshotService!
    private(set) var automatic: AutomaticScreenshots!
    let sleeper: FakeSleeper

    init(immediateSleeps: Int = 0) throws {
        root = try makeTemporaryDirectory()
        store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        guard let defaults = UserDefaults(suiteName: defaultsName) else { throw FakeCaptureError() }
        settings = AppSettings(defaults: defaults)
        sleeper = FakeSleeper(immediate: immediateSleeps)
        service = ScreenshotService(
            store: store, capturer: capturer, recognizer: recognizer, activeSession: { [unowned self] in session },
            isPaused: { [unowned self] in isPaused }, now: { [unowned self] in clock }, calendar: utcCalendar)
        service.onEvent = { [unowned self] in events.append($0) }
        let sleeper = sleeper
        automatic = AutomaticScreenshots(
            settings: settings, screenshots: service, capturer: capturer, pointer: { CGPoint(x: 30, y: 40) }, now: { [unowned self] in clock },
            setPermissionMissing: { [unowned self] in permissionMissing.append($0) }, sleep: { try await sleeper.sleep($0) })
    }

    func cleanUp() {
        UserDefaults(suiteName: defaultsName)?.removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    func startRecording() throws -> Session {
        let started = try store.createSession(kind: .meeting, appID: "zoom", appName: "Zoom", title: "Zoom", startedAt: date(0), calendar: utcCalendar)
        session = started
        automatic.recordingStarted(started)
        return started
    }

    /// Runs one sampling step at `seconds` after the start of the recording.
    func sample(_ screen: ScreenThumbnail, at seconds: TimeInterval) async {
        clock = date(seconds)
        capturer.samples = [screen]
        await automatic.sample()
        await service.idle()
    }

    var screenshots: [Screenshot] {
        guard let id = session?.id else { return [] }
        return (try? store.screenshots(for: id)) ?? []
    }
}

@MainActor
@Suite struct AutomaticScreenshotsTests {
    private func withHarness(immediateSleeps: Int = 0, _ body: (Harness) async throws -> Void) async throws {
        let harness = try Harness(immediateSleeps: immediateSleeps)
        defer { harness.cleanUp() }
        try await body(harness)
        harness.automatic.recordingEnded()
    }

    // MARK: Start

    @Test func aScreenshotIsTakenWhenTheRecordingStartsWhenAskedFor() async throws {
        try await withHarness { harness in
            harness.settings.screenshotAtStart = true
            let session = try harness.startRecording()
            await harness.automatic.takeStartScreenshot()
            await harness.service.idle()
            let screenshot = try #require(harness.screenshots.first)
            #expect(harness.screenshots.count == 1)
            #expect(screenshot.origin == .start)
            #expect(screenshot.sessionID == session.id)
            #expect(screenshot.relativePath.hasPrefix(session.folderPath + "/screenshot-"))
            #expect(harness.capturer.points == [CGPoint(x: 30, y: 40)])
        }
    }

    @Test func noScreenshotIsTakenAtTheStartUnlessAskedFor() async throws {
        try await withHarness { harness in
            try harness.startRecording()
            await harness.automatic.takeStartScreenshot()
            #expect(harness.screenshots.isEmpty)
            #expect(harness.capturer.points.isEmpty)
        }
    }

    @Test func theStartScreenshotIsTakenTwoSecondsAfterTheRecordingStarts() async throws {
        try await withHarness(immediateSleeps: 1) { harness in
            harness.settings.screenshotAtStart = true
            harness.capturer.samples = [thumbnail()]
            try harness.startRecording()
            for _ in 0..<500 where harness.screenshots.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            #expect(harness.screenshots.map(\.origin) == [.start])
            #expect(harness.sleeper.durations.first == .seconds(2))
            #expect(AutomaticScreenshots.startDelay == .seconds(2))
        }
    }

    @Test func theScreenIsSampledEveryFiveSeconds() async throws {
        try await withHarness(immediateSleeps: 3) { harness in
            harness.settings.screenshotOnChange = true
            harness.capturer.samples = [thumbnail(), thumbnail()]
            try harness.startRecording()
            for _ in 0..<500 where harness.capturer.samplePoints.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(Array(harness.sleeper.durations.prefix(3)) == [.seconds(2), .seconds(5), .seconds(5)])
        }
    }

    // MARK: Silence

    @Test func automaticScreenshotsAreSilent() async throws {
        try await withHarness { harness in
            harness.settings.screenshotAtStart = true
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.capturer.samples = [thumbnail()]
            await harness.automatic.takeStartScreenshot()
            await harness.sample(thumbnail(200), at: 125)
            await harness.service.idle()
            #expect(harness.screenshots.count == 2)
            #expect(harness.events.isEmpty)
        }
    }

    @Test func aManualScreenshotStillFlashesAndSaysSoAndIsManual() async throws {
        try await withHarness { harness in
            try harness.startRecording()
            await harness.service.take(at: .zero)
            await harness.service.idle()
            #expect(harness.events.count == 2)
            #expect(harness.screenshots.map(\.origin) == [.manual])
        }
    }

    // MARK: Timed and on change

    @Test func aTimedScreenshotIsTakenWhenTheIntervalHasPassed() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            await harness.sample(thumbnail(), at: 5)
            #expect(harness.screenshots.isEmpty)
            await harness.sample(thumbnail(), at: 120)
            #expect(harness.screenshots.map(\.origin) == [.timed])
            #expect(harness.screenshots.first?.offsetMs == 120_000)
        }
    }

    @Test func aChangedScreenThatSettlesIsTaken() async throws {
        try await withHarness { harness in
            harness.settings.screenshotOnChange = true
            try harness.startRecording()
            await harness.sample(thumbnail(40), at: 5)
            await harness.sample(thumbnail(200), at: 10)
            #expect(harness.screenshots.isEmpty)
            await harness.sample(thumbnail(200), at: 15)
            #expect(harness.screenshots.map(\.origin) == [.change])
        }
    }

    @Test func aManualScreenshotCountsAsTheLastScreenshot() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.clock = date(100)
            harness.capturer.samples = [thumbnail()]
            await harness.service.take(at: .zero)
            let manual = try #require(harness.screenshots.first)
            harness.automatic.screenshotTaken(manual)
            for _ in 0..<500 where !harness.capturer.samples.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            await harness.sample(thumbnail(), at: 125)
            #expect(harness.screenshots.map(\.origin) == [.manual])
            await harness.sample(thumbnail(200), at: 220)
            #expect(harness.screenshots.map(\.origin) == [.manual, .timed])
        }
    }

    @Test func aScreenshotOfAnotherRecordingIsNotCounted() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.capturer.samples = [thumbnail()]
            var other = Screenshot(
                sessionID: 999, takenAt: date(100), offsetMs: nil, relativePath: "x.heic", width: 1, height: 1, displayName: "D", text: nil,
                textStatus: .pending)
            other.id = 1
            harness.automatic.screenshotTaken(other)
            await Task.yield()
            #expect(harness.capturer.samples.count == 1)
        }
    }

    // MARK: Pause, end, options

    @Test func nothingIsTakenWhilePaused() async throws {
        try await withHarness { harness in
            harness.settings.screenshotAtStart = true
            harness.settings.screenshotInterval = .minutes2
            harness.settings.screenshotOnChange = true
            try harness.startRecording()
            harness.isPaused = true
            harness.automatic.recordingPaused()
            await harness.automatic.takeStartScreenshot()
            await harness.sample(thumbnail(), at: 200)
            await harness.sample(thumbnail(), at: 205)
            #expect(harness.screenshots.isEmpty)
            #expect(harness.capturer.points.isEmpty && harness.capturer.samplePoints.isEmpty)
        }
    }

    @Test func screenshotsContinueAfterAResume() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.isPaused = true
            harness.automatic.recordingPaused()
            harness.isPaused = false
            harness.automatic.recordingResumed()
            await harness.sample(thumbnail(), at: 130)
            #expect(harness.screenshots.map(\.origin) == [.timed])
        }
    }

    @Test func nothingIsTakenAfterTheRecordingEnds() async throws {
        try await withHarness { harness in
            harness.settings.screenshotAtStart = true
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.automatic.recordingEnded()
            await harness.automatic.takeStartScreenshot()
            await harness.sample(thumbnail(), at: 200)
            #expect(harness.screenshots.isEmpty)
            #expect(harness.capturer.points.isEmpty && harness.capturer.samplePoints.isEmpty)
        }
    }

    @Test func nothingIsSampledWithBothOptionsOff() async throws {
        try await withHarness { harness in
            try harness.startRecording()
            await harness.sample(thumbnail(), at: 200)
            #expect(harness.capturer.samplePoints.isEmpty && harness.screenshots.isEmpty)
        }
    }

    @Test func anOptionSwitchedOnMidRecordingTakesEffectAtTheNextSample() async throws {
        try await withHarness { harness in
            try harness.startRecording()
            await harness.sample(thumbnail(), at: 5)
            harness.settings.screenshotInterval = .minutes2
            await harness.sample(thumbnail(), at: 130)
            #expect(harness.screenshots.map(\.origin) == [.timed])
            harness.settings.screenshotInterval = .off
            await harness.sample(thumbnail(), at: 400)
            #expect(harness.screenshots.count == 1)
        }
    }

    @Test func aScreenshotOfARecordingThatHasEndedIsNotSaved() async throws {
        try await withHarness { harness in
            try harness.startRecording()
            let saved = await harness.service.takeAutomatically(at: .zero, origin: .timed, forSession: 999)
            #expect(saved == nil)
            #expect(harness.screenshots.isEmpty)
            #expect(harness.events.isEmpty)
        }
    }

    // MARK: Hold

    @Test func nothingIsTakenWhileOnHold() async throws {
        try await withHarness { harness in
            harness.settings.screenshotAtStart = true
            harness.settings.screenshotInterval = .minutes2
            harness.settings.screenshotOnChange = true
            try harness.startRecording()
            harness.automatic.setOnHold(true)
            #expect(harness.automatic.isOnHold)
            await harness.automatic.takeStartScreenshot()
            await harness.sample(thumbnail(), at: 200)
            await harness.sample(thumbnail(200), at: 205)
            #expect(harness.screenshots.isEmpty)
            #expect(harness.capturer.points.isEmpty && harness.capturer.samplePoints.isEmpty)
        }
    }

    @Test func screenshotsContinueAfterTheHoldIsReleased() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.automatic.setOnHold(true)
            harness.automatic.setOnHold(false)
            #expect(!harness.automatic.isOnHold)
            await harness.sample(thumbnail(), at: 130)
            #expect(harness.screenshots.map(\.origin) == [.timed])
        }
    }

    @Test func aManualScreenshotDuringAHoldCountsAsTheLastScreenshot() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.automatic.setOnHold(true)
            harness.clock = date(100)
            harness.capturer.samples = [thumbnail()]
            await harness.service.take(at: .zero)
            let manual = try #require(harness.screenshots.first)
            harness.automatic.screenshotTaken(manual)
            for _ in 0..<500 where !harness.capturer.samples.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            harness.automatic.setOnHold(false)
            await harness.sample(thumbnail(), at: 125)
            #expect(harness.screenshots.map(\.origin) == [.manual])
            await harness.sample(thumbnail(200), at: 220)
            #expect(harness.screenshots.map(\.origin) == [.manual, .timed])
        }
    }

    @Test func theHoldIsGoneWhenTheNextRecordingStarts() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.automatic.setOnHold(true)
            try harness.startRecording()
            #expect(!harness.automatic.isOnHold)
            await harness.sample(thumbnail(), at: 130)
            #expect(harness.screenshots.map(\.origin) == [.timed])
        }
    }

    @Test func theHoldEndsWithTheRecording() async throws {
        try await withHarness { harness in
            try harness.startRecording()
            harness.automatic.setOnHold(true)
            harness.automatic.recordingEnded()
            #expect(!harness.automatic.isOnHold)
        }
    }

    @Test func aHoldWithoutARecordingDoesNothing() async throws {
        try await withHarness { harness in
            harness.automatic.setOnHold(true)
            #expect(!harness.automatic.isOnHold)
        }
    }

    @Test func screenshotsResumeOnlyWhenTheHoldAndThePauseAreBothOver() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.automatic.setOnHold(true)
            harness.isPaused = true
            harness.automatic.recordingPaused()
            harness.automatic.setOnHold(false)
            await harness.sample(thumbnail(), at: 130)
            #expect(harness.screenshots.isEmpty)
            harness.isPaused = false
            harness.automatic.recordingResumed()
            await harness.sample(thumbnail(), at: 260)
            #expect(harness.screenshots.map(\.origin) == [.timed])
        }
    }

    @Test func screenshotsResumeOnlyWhenThePauseAndTheHoldAreBothOver() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.isPaused = true
            harness.automatic.recordingPaused()
            harness.automatic.setOnHold(true)
            harness.isPaused = false
            harness.automatic.recordingResumed()
            await harness.sample(thumbnail(), at: 130)
            #expect(harness.screenshots.isEmpty)
            harness.automatic.setOnHold(false)
            await harness.sample(thumbnail(), at: 260)
            #expect(harness.screenshots.map(\.origin) == [.timed])
        }
    }

    // MARK: Failures and permission

    @Test func aFailedCaptureIsSkippedAndNothingIsDisturbed() async throws {
        try await withHarness { harness in
            harness.settings.screenshotAtStart = true
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.capturer.fails = true
            await harness.automatic.takeStartScreenshot()
            await harness.sample(thumbnail(), at: 125)
            #expect(harness.screenshots.isEmpty)
            #expect(harness.events.isEmpty)
            harness.capturer.fails = false
            await harness.sample(thumbnail(200), at: 250)
            #expect(harness.screenshots.map(\.origin) == [.timed])
        }
    }

    @Test func aFailedSampleIsSkipped() async throws {
        try await withHarness { harness in
            harness.settings.screenshotOnChange = true
            try harness.startRecording()
            harness.capturer.samples = []
            await harness.automatic.sample()
            #expect(harness.screenshots.isEmpty && harness.events.isEmpty)
        }
    }

    @Test func aMissingScreenRecordingPermissionIsReportedAndNothingIsTaken() async throws {
        try await withHarness { harness in
            harness.settings.screenshotAtStart = true
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            harness.capturer.isPermitted = false
            await harness.automatic.takeStartScreenshot()
            await harness.sample(thumbnail(), at: 130)
            #expect(harness.permissionMissing == [true, true])
            #expect(harness.screenshots.isEmpty && harness.events.isEmpty)
            #expect(harness.capturer.points.isEmpty && harness.capturer.samplePoints.isEmpty)
            harness.capturer.isPermitted = true
            await harness.sample(thumbnail(), at: 135)
            #expect(harness.permissionMissing == [true, true, false])
        }
    }

    // MARK: Limits

    @Test func aRecordingStopsTakingAutomaticScreenshotsAfter240() async throws {
        try await withHarness { harness in
            harness.settings.screenshotInterval = .minutes2
            try harness.startRecording()
            for index in 1...(ScreenshotSampling.maximumAutomatic + 3) {
                await harness.sample(thumbnail(index.isMultiple(of: 2) ? 20 : 220), at: TimeInterval(index * 125))
            }
            #expect(harness.screenshots.count == ScreenshotSampling.maximumAutomatic)
        }
    }
}
