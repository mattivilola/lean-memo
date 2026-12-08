// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore
@testable import LeanMemoUI

@Suite struct SessionRowStateTests {
    private func session(_ status: Session.TranscriptStatus) -> Session {
        Session(
            id: 1, kind: .meeting, appID: nil, appName: nil, title: "Zoom", startedAt: Date(timeIntervalSince1970: 0),
            endedAt: Date(timeIntervalSince1970: 60), status: .done, folderPath: "x", audioFile: "audio.m4a", consentLineCopied: false,
            transcriptStatus: status)
    }

    @Test func aRecordingWithoutATranscriptOrWithAFinishedOneShowsNothing() {
        #expect(SessionRowState(session(.none))?.transcript == TranscriptRowState.none)
        #expect(SessionRowState(session(.done))?.transcript == TranscriptRowState.none)
    }

    @Test func queuedAndFailedTranscriptsShowAsSuch() {
        #expect(SessionRowState(session(.pending))?.transcript == .waiting)
        #expect(SessionRowState(session(.failed))?.transcript == .failed)
    }

    @Test func aRunningTranscriptShowsItsProgressAsAPercentage() {
        #expect(SessionRowState(session(.running), progress: 0.424)?.transcript == .transcribing(percent: 42))
        #expect(SessionRowState(session(.running), progress: 0)?.transcript == .transcribing(percent: 0))
        #expect(SessionRowState(session(.running), progress: 1.7)?.transcript == .transcribing(percent: 100))
    }

    @Test func aRunningTranscriptThatIsNotBeingWorkedOnIsWaiting() {
        #expect(SessionRowState(session(.running))?.transcript == .waiting)
    }
}
