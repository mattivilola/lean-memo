// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing
@testable import LeanMemoCapture

@Suite struct SilenceWatchdogTests {
    @Test func reportsAfterFiveSilentSecondsWhileOthersRenderAndClearsWhenAudioReturns() {
        var watchdog = SilenceWatchdog { true }
        for _ in 0..<4 { #expect(watchdog.observe(systemPeak: 0) == nil) }
        #expect(watchdog.observe(systemPeak: 0) == true)
        #expect(watchdog.observe(systemPeak: 0) == nil)
        #expect(watchdog.observe(systemPeak: 0.01) == false)
        #expect(watchdog.observe(systemPeak: 0.01) == nil)
    }

    @Test func staysQuietWhenNobodyRenders() {
        var watchdog = SilenceWatchdog { false }
        for _ in 0..<20 { #expect(watchdog.observe(systemPeak: 0) == nil) }
    }

    @Test func interruptionRestartsTheCount() {
        var watchdog = SilenceWatchdog { true }
        for _ in 0..<4 { _ = watchdog.observe(systemPeak: 0) }
        watchdog.interrupt()
        #expect(watchdog.observe(systemPeak: 0) == nil)
    }
}
