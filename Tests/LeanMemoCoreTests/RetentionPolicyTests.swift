// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct RetentionPolicyTests {
    private func session(id: Int64, audio: String? = "audio.m4a", status: Session.Status = .done, startedDaysAgo: Double, endedDaysAgo: Double? = nil) -> Session {
        let now = date()
        return Session(
            id: id, kind: .note, title: "t", startedAt: now.addingTimeInterval(-startedDaysAgo * 86_400),
            endedAt: endedDaysAgo.map { now.addingTimeInterval(-$0 * 86_400) }, status: status,
            folderPath: "Sessions/x", audioFile: audio, consentLineCopied: false
        )
    }

    @Test func expiresOnlyOlderThanRetention() {
        let sessions = [
            session(id: 1, startedDaysAgo: 8, endedDaysAgo: 8),
            session(id: 2, startedDaysAgo: 7, endedDaysAgo: 7),
            session(id: 3, startedDaysAgo: 6, endedDaysAgo: 6),
        ]
        #expect(RetentionPolicy.sessionsWithExpiredAudio(sessions, retention: .days7, now: date()).map(\.id) == [1])
    }

    @Test func usesStartWhenNotEnded() {
        let sessions = [session(id: 1, status: .interrupted, startedDaysAgo: 40)]
        #expect(RetentionPolicy.sessionsWithExpiredAudio(sessions, retention: .days30, now: date()).count == 1)
    }

    @Test func skipsRecordingAndAudioless() {
        let sessions = [
            session(id: 1, status: .recording, startedDaysAgo: 400),
            session(id: 2, audio: nil, startedDaysAgo: 400, endedDaysAgo: 400),
        ]
        #expect(RetentionPolicy.sessionsWithExpiredAudio(sessions, retention: .days7, now: date()).isEmpty)
    }

    @Test func foreverKeepsEverything() {
        let sessions = [session(id: 1, startedDaysAgo: 4000, endedDaysAgo: 4000)]
        #expect(RetentionPolicy.sessionsWithExpiredAudio(sessions, retention: .forever, now: date()).isEmpty)
    }

    @Test func retentionDays() {
        #expect(AudioRetention.allCases.map(\.days) == [7, 30, 90, 180, 365, nil])
    }

    @Test func sixMonthsAndOneYearKeepAudioThatLong() {
        let sessions = [
            session(id: 1, startedDaysAgo: 366, endedDaysAgo: 366),
            session(id: 2, startedDaysAgo: 181, endedDaysAgo: 181),
            session(id: 3, startedDaysAgo: 179, endedDaysAgo: 179),
        ]
        #expect(RetentionPolicy.sessionsWithExpiredAudio(sessions, retention: .days180, now: date()).map(\.id) == [1, 2])
        #expect(RetentionPolicy.sessionsWithExpiredAudio(sessions, retention: .days365, now: date()).map(\.id) == [1])
    }
}
