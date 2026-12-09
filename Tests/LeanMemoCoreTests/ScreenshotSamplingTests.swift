// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct ScreenshotSamplingTests {
    private let screenA = thumbnail(40)
    private let screenB = thumbnail(120)
    private let screenC = thumbnail(200)
    private let onChange = ScreenshotSampling.Options(interval: .off, onChange: true)
    private let every2Minutes = ScreenshotSampling.Options(interval: .minutes2, onChange: false)
    private let both = ScreenshotSampling.Options(interval: .minutes2, onChange: true)

    private func sample(_ machine: inout ScreenshotSampling, _ screen: ScreenThumbnail?, at seconds: TimeInterval, _ options: ScreenshotSampling.Options) -> ScreenshotSampling.Effect? {
        machine.handle(.sample(screen, at: date(seconds)), options: options)
    }

    // MARK: On change

    @Test func aChangedScreenThatSettlesIsCaptured() {
        var machine = ScreenshotSampling(startedAt: date())
        #expect(sample(&machine, screenA, at: 5, onChange) == nil)
        #expect(sample(&machine, screenB, at: 10, onChange) == nil)
        #expect(sample(&machine, screenB, at: 15, onChange) == .capture(.change))
    }

    @Test func aScreenThatKeepsMovingIsNeverCaptured() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, onChange)
        for (index, screen) in [screenB, screenC, screenB, screenC, screenB, screenC, screenB].enumerated() {
            #expect(sample(&machine, screen, at: TimeInterval(10 + index * 5), onChange) == nil)
        }
    }

    @Test func aScreenThatStaysTheSameIsNotCaptured() {
        var machine = ScreenshotSampling(startedAt: date())
        for index in 1...40 {
            #expect(sample(&machine, screenA, at: TimeInterval(index * 5), onChange) == nil)
        }
    }

    @Test func aSmallChangeIsNotEnough() {
        var machine = ScreenshotSampling(startedAt: date())
        let small = thumbnail(40, differing: 100)
        _ = sample(&machine, screenA, at: 5, onChange)
        #expect(sample(&machine, small, at: 10, onChange) == nil)
        #expect(sample(&machine, small, at: 15, onChange) == nil)
    }

    @Test func aScreenIsNotCapturedTwiceForTheSameChange() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, onChange)
        _ = sample(&machine, screenB, at: 10, onChange)
        #expect(sample(&machine, screenB, at: 15, onChange) == .capture(.change))
        for index in 4...20 {
            #expect(sample(&machine, screenB, at: TimeInterval(index * 5), onChange) == nil)
        }
    }

    @Test func theScreenAtTheFirstSampleIsOnlyAStartingPoint() {
        var machine = ScreenshotSampling(startedAt: date())
        #expect(sample(&machine, screenA, at: 5, onChange) == nil)
        #expect(sample(&machine, screenA, at: 10, onChange) == nil)
    }

    @Test func aMissingSampleBreaksTheSettlingOfAChange() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, onChange)
        _ = sample(&machine, screenB, at: 10, onChange)
        #expect(sample(&machine, nil, at: 15, onChange) == nil)
        #expect(sample(&machine, screenB, at: 20, onChange) == nil)
        #expect(sample(&machine, screenB, at: 25, onChange) == .capture(.change))
    }

    // MARK: Timed

    @Test func aScreenshotIsDueWhenTheIntervalHasPassed() {
        var machine = ScreenshotSampling(startedAt: date())
        #expect(sample(&machine, screenA, at: 115, every2Minutes) == nil)
        #expect(sample(&machine, screenA, at: 120, every2Minutes) == .capture(.timed))
    }

    @Test func eachIntervalHasItsLength() {
        for (interval, seconds) in [(ScreenshotInterval.minutes2, 120.0), (.minutes5, 300), (.minutes10, 600)] {
            var machine = ScreenshotSampling(startedAt: date())
            let options = ScreenshotSampling.Options(interval: interval, onChange: false)
            #expect(sample(&machine, screenA, at: seconds - 5, options) == nil)
            #expect(sample(&machine, screenA, at: seconds, options) == .capture(.timed))
        }
    }

    @Test func aTimedScreenshotIsSkippedWhileTheScreenLooksTheSame() {
        var machine = ScreenshotSampling(startedAt: date())
        #expect(sample(&machine, screenA, at: 120, every2Minutes) == .capture(.timed))
        #expect(sample(&machine, screenA, at: 240, every2Minutes) == nil)
        #expect(sample(&machine, screenA, at: 245, every2Minutes) == nil)
        // The screen differs from the one in the last screenshot at the next sample, so that one is captured.
        #expect(sample(&machine, screenB, at: 250, every2Minutes) == .capture(.timed))
    }

    @Test func underTwoPercentCountsAsTheSameScreen() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 120, every2Minutes)
        let cells = ScreenThumbnail.width * ScreenThumbnail.height
        let almost = Int((ScreenThumbnail.Difference.sameShare * Double(cells)).rounded(.up)) - 1
        #expect(sample(&machine, thumbnail(40, differing: almost), at: 240, every2Minutes) == nil)
        #expect(sample(&machine, thumbnail(40, differing: almost + 1), at: 245, every2Minutes) == .capture(.timed))
    }

    @Test func theIntervalIsCountedFromTheLastScreenshot() {
        var machine = ScreenshotSampling(startedAt: date())
        #expect(sample(&machine, screenA, at: 120, every2Minutes) == .capture(.timed))
        #expect(sample(&machine, screenB, at: 230, every2Minutes) == nil)
        #expect(sample(&machine, screenB, at: 240, every2Minutes) == .capture(.timed))
    }

    // MARK: Gap and cap

    @Test func twoAutomaticScreenshotsAreAtLeastTwentySecondsApart() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, both)
        _ = sample(&machine, screenB, at: 10, both)
        #expect(sample(&machine, screenB, at: 15, both) == .capture(.change))
        _ = sample(&machine, screenC, at: 20, both)
        #expect(sample(&machine, screenC, at: 25, both) == nil)
        #expect(sample(&machine, screenC, at: 30, both) == nil)
        #expect(sample(&machine, screenC, at: 34, both) == nil)
        #expect(sample(&machine, screenC, at: 35, both) == .capture(.change))
    }

    @Test func aManualScreenshotDoesNotCountTowardsTheGap() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, onChange)
        machine.handle(.screenshotTaken(sample: screenA, at: date(9), isAutomatic: false), options: onChange)
        _ = sample(&machine, screenB, at: 10, onChange)
        #expect(sample(&machine, screenB, at: 11, onChange) == .capture(.change))
    }

    @Test func aRecordingHasAtMost240AutomaticScreenshots() {
        var machine = ScreenshotSampling(startedAt: date())
        for index in 1...239 {
            machine.handle(.screenshotTaken(sample: screenA, at: date(TimeInterval(index)), isAutomatic: true), options: every2Minutes)
        }
        #expect(!machine.isExhausted)
        #expect(sample(&machine, screenB, at: 1_000, every2Minutes) == .capture(.timed))
        #expect(machine.isExhausted)
        #expect(sample(&machine, screenC, at: 2_000, every2Minutes) == nil)
        #expect(sample(&machine, screenA, at: 3_000, both) == nil)
        #expect(ScreenshotSampling.maximumAutomatic == 240)
    }

    @Test func manualScreenshotsAreNotCounted() {
        var machine = ScreenshotSampling(startedAt: date())
        for index in 1...300 {
            machine.handle(.screenshotTaken(sample: screenA, at: date(TimeInterval(index)), isAutomatic: false), options: every2Minutes)
        }
        #expect(!machine.isExhausted)
    }

    // MARK: Manual screenshots

    @Test func aManualScreenshotRestartsTheTimer() {
        var machine = ScreenshotSampling(startedAt: date())
        machine.handle(.screenshotTaken(sample: screenA, at: date(100), isAutomatic: false), options: every2Minutes)
        #expect(sample(&machine, screenB, at: 125, every2Minutes) == nil)
        #expect(sample(&machine, screenB, at: 215, every2Minutes) == nil)
        #expect(sample(&machine, screenB, at: 220, every2Minutes) == .capture(.timed))
    }

    @Test func aManualScreenshotBecomesTheScreenToCompareWith() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, onChange)
        machine.handle(.screenshotTaken(sample: screenB, at: date(8), isAutomatic: false), options: onChange)
        // The screen is now the one that was just captured, so it is not a change.
        _ = sample(&machine, screenB, at: 10, onChange)
        #expect(sample(&machine, screenB, at: 15, onChange) == nil)
        _ = sample(&machine, screenC, at: 20, onChange)
        #expect(sample(&machine, screenC, at: 25, onChange) == .capture(.change))
    }

    @Test func aScreenshotWithoutASampleLetsTheNextSampleBeTheStartingPoint() {
        var machine = ScreenshotSampling(startedAt: date())
        machine.handle(.screenshotTaken(sample: nil, at: date(4), isAutomatic: false), options: both)
        #expect(sample(&machine, screenB, at: 5, both) == nil)
        #expect(sample(&machine, screenB, at: 10, both) == nil)
        _ = sample(&machine, screenC, at: 15, both)
        #expect(sample(&machine, screenC, at: 20, both) == .capture(.change))
    }

    // MARK: Pause

    @Test func nothingIsCapturedWhilePaused() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, both)
        machine.handle(.paused, options: both)
        for index in 2...40 {
            #expect(sample(&machine, screenB, at: TimeInterval(index * 5), both) == nil)
        }
    }

    @Test func afterAPauseAChangeNeedsTwoSamplesToSettle() {
        var machine = ScreenshotSampling(startedAt: date())
        _ = sample(&machine, screenA, at: 5, onChange)
        _ = sample(&machine, screenB, at: 10, onChange)
        machine.handle(.paused, options: onChange)
        machine.handle(.resumed, options: onChange)
        #expect(sample(&machine, screenB, at: 100, onChange) == nil)
        #expect(sample(&machine, screenB, at: 105, onChange) == .capture(.change))
    }

    // MARK: Options

    @Test func nothingIsCapturedWithBothOptionsOff() {
        var machine = ScreenshotSampling(startedAt: date())
        let off = ScreenshotSampling.Options(interval: .off, onChange: false)
        for index in 1...100 {
            #expect(sample(&machine, index.isMultiple(of: 2) ? screenA : screenB, at: TimeInterval(index * 5), off) == nil)
        }
    }

    @Test func switchingAnOptionOnMidRecordingStartsFromTheScreenThen() {
        var machine = ScreenshotSampling(startedAt: date())
        let off = ScreenshotSampling.Options(interval: .off, onChange: false)
        #expect(sample(&machine, screenA, at: 5, off) == nil)
        #expect(sample(&machine, screenB, at: 10, off) == nil)
        // The screen at the first sample with an option on is the starting point.
        #expect(sample(&machine, screenB, at: 15, onChange) == nil)
        #expect(sample(&machine, screenB, at: 20, onChange) == nil)
        _ = sample(&machine, screenC, at: 25, onChange)
        #expect(sample(&machine, screenC, at: 30, onChange) == .capture(.change))
    }

    @Test func switchingTheIntervalOnLateCapturesAtOnceWhenItIsDue() {
        var machine = ScreenshotSampling(startedAt: date())
        let off = ScreenshotSampling.Options(interval: .off, onChange: false)
        #expect(sample(&machine, screenA, at: 5, off) == nil)
        #expect(sample(&machine, screenA, at: 300, every2Minutes) == .capture(.timed))
    }

    @Test func switchingAnOptionOffStopsCapturing() {
        var machine = ScreenshotSampling(startedAt: date())
        let off = ScreenshotSampling.Options(interval: .off, onChange: false)
        #expect(sample(&machine, screenA, at: 120, every2Minutes) == .capture(.timed))
        #expect(sample(&machine, screenB, at: 240, off) == nil)
        #expect(sample(&machine, screenC, at: 360, off) == nil)
    }

    @Test func theSamplingRateIsFiveSeconds() {
        #expect(ScreenshotSampling.sampleInterval == .seconds(5))
        #expect(ScreenshotSampling.minimumGap == 20)
    }
}
