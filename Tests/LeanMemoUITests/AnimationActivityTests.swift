// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import LeanMemoUI

@MainActor
@Suite struct AnimationActivityTests {
    @Test func badgePulseRequiresAllActiveVisibilityAndPowerConditions() {
        #expect(AnimationActivityPolicy.shouldPulseBadge(
            breathes: true, reduceMotion: false, holdsStill: false, lowPowerMode: false, windowVisible: true))
        #expect(!AnimationActivityPolicy.shouldPulseBadge(
            breathes: false, reduceMotion: false, holdsStill: false, lowPowerMode: false, windowVisible: true))
        #expect(!AnimationActivityPolicy.shouldPulseBadge(
            breathes: true, reduceMotion: true, holdsStill: false, lowPowerMode: false, windowVisible: true))
        #expect(!AnimationActivityPolicy.shouldPulseBadge(
            breathes: true, reduceMotion: false, holdsStill: true, lowPowerMode: false, windowVisible: true))
        #expect(!AnimationActivityPolicy.shouldPulseBadge(
            breathes: true, reduceMotion: false, holdsStill: false, lowPowerMode: true, windowVisible: true))
        #expect(!AnimationActivityPolicy.shouldPulseBadge(
            breathes: true, reduceMotion: false, holdsStill: false, lowPowerMode: false, windowVisible: false))
    }

    @Test func timelinePausesWhenHiddenOrHeldStill() {
        #expect(!AnimationActivityPolicy.shouldPauseTimeline(holdsStill: false, windowVisible: true))
        #expect(AnimationActivityPolicy.shouldPauseTimeline(holdsStill: true, windowVisible: true))
        #expect(AnimationActivityPolicy.shouldPauseTimeline(holdsStill: false, windowVisible: false))
        #expect(AnimationActivityPolicy.shouldPauseTimeline(holdsStill: true, windowVisible: false))
    }

    @Test func windowVisibilityObserverReportsFalseWhenDetachedHiddenOrClosing() async {
        var reported: [Bool] = []
        let view = WindowVisibilityObserver.ObserverView()
        view.onChange = { reported.append($0) }

        view.evaluate()
        await Task.yield()
        #expect(reported == [false])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        await Task.yield()
        #expect(reported.last == false)

        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        await Task.yield()
        #expect(reported.last == false)
    }

    @Test func breathingBadgeLaysOutWithoutTimelineUpdatesWhenOffScreen() {
        let badge = RecordingBadge(diameter: 10, color: BrandColor.Screen.recording, ring: BrandColor.Screen.deep, breathes: true)
        let host = NSHostingView(rootView: badge)
        let size = host.fittingSize
        #expect(size.width > 10 && size.height > 10)
    }
}
