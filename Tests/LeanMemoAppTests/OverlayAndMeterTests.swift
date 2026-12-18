// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
@Suite struct OverlayAndMeterTests {
    @Test func indicatorHostMountsNothingWhenIdleOrHidden() {
        let capture = ActiveCapture(origin: .note, startedAt: .now, isMicMuted: false)
        let mutedCapture = ActiveCapture(origin: .note, startedAt: .now, isMicMuted: true)
        let meeting = MeetingCandidate(appID: "zoom", appName: "Zoom", kind: .native)

        #expect(IndicatorHost.state(for: .idle, isPresented: false) == nil)
        #expect(IndicatorHost.state(for: .idle, isPresented: true) == nil)
        #expect(IndicatorHost.state(for: .disabled, isPresented: true) == nil)
        #expect(IndicatorHost.state(for: .countdown(meeting, deadline: .now.addingTimeInterval(5)), isPresented: true) == nil)
        #expect(IndicatorHost.state(for: .recording(capture), isPresented: false) == nil)
        #expect(IndicatorHost.state(for: .paused(capture), isPresented: false) == nil)

        #expect(IndicatorHost.state(for: .recording(capture), isPresented: true) == .recording)
        #expect(IndicatorHost.state(for: .recording(mutedCapture), isPresented: true) == .muted)
        #expect(IndicatorHost.state(for: .paused(capture), isPresented: true) == .paused)
    }

    @Test func meterDriverSupportsPauseAndViewerToggling() {
        let driver = MeterDriver(recorder: RecorderAdapter { _ in })
        driver.setVisible(true, for: .indicator)
        driver.setPaused(true)
        driver.setPaused(false)
        driver.setVisible(false, for: .indicator)
        #expect(driver.meter.elapsed == 0)
    }
}
