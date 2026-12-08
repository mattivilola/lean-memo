// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import Testing
@testable import LeanMemo

@MainActor
@Suite struct RelaunchGateTests {
    @Test func anIdleAppMayRelaunchAtOnce() {
        let gate = RelaunchGate()
        #expect(!gate.postpone(isCapturing: false) { Issue.record("must not be held") })
    }

    @Test func aRecordingHoldsTheRelaunchUntilTheCaptureEnds() {
        let gate = RelaunchGate()
        var relaunches = 0
        #expect(gate.postpone(isCapturing: true) { relaunches += 1 })
        gate.captureDidChange(isCapturing: true)
        #expect(relaunches == 0)
        gate.captureDidChange(isCapturing: false)
        #expect(relaunches == 1)
    }

    @Test func aHeldRelaunchRunsOnlyOnce() {
        let gate = RelaunchGate()
        var relaunches = 0
        _ = gate.postpone(isCapturing: true) { relaunches += 1 }
        gate.captureDidChange(isCapturing: false)
        gate.captureDidChange(isCapturing: false)
        #expect(relaunches == 1)
    }

    @Test func aCaptureThatEndsWithNothingHeldDoesNothing() {
        RelaunchGate().captureDidChange(isCapturing: false)
    }
}

@MainActor
@Suite struct UpdatesTests {
    private let key = "8nrLjbsTNR0N01CLy2/kqft2jiFRGEPhXplPDp0pdeY="

    @Test func onlyAnOfficialBuildWithAPublicKeyHasAnUpdater() {
        #expect(Updates.hasUpdater(flavor: .official, publicKey: key))
        #expect(!Updates.hasUpdater(flavor: .community, publicKey: key))
        #expect(!Updates.hasUpdater(flavor: .official, publicKey: nil))
        #expect(!Updates.hasUpdater(flavor: .official, publicKey: "  \n"))
        #expect(!Updates.hasUpdater(flavor: .official, publicKey: 42))
    }

    @Test func aCommunityBuildHasNoUpdater() {
        let updates = Updates(isCapturing: { false }, flavor: .community)
        #expect(!updates.isAvailable)
        #expect(!updates.automaticallyChecks)
        updates.checkForUpdates()
        updates.captureDidChange(isCapturing: false)
        #expect(updates.availableVersion == nil)
    }
}
