// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum RetentionPolicy {
    public static func sessionsWithExpiredAudio(_ sessions: [Session], retention: AudioRetention, now: Date) -> [Session] {
        guard let days = retention.days else { return [] }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return sessions.filter { session in
            session.audioFile != nil && session.status != .recording && (session.endedAt ?? session.startedAt) < cutoff
        }
    }
}
