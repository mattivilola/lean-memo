// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

enum ElapsedTime {
    /// `4:07` below one hour, `1:04:07` from one hour.
    static func string(_ interval: TimeInterval) -> String {
        let total = Int(max(interval, 0))
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

enum WholeMegabytes {
    /// Whole megabytes, so the speech model reads as 875 MB and not as 875.1 MB.
    static func string(_ bytes: Int64, locale: Locale) -> String {
        let megabytes: Int64 = 1_000_000
        return ((bytes + megabytes / 2) / megabytes * megabytes).formatted(.byteCount(style: .file).locale(locale))
    }
}
