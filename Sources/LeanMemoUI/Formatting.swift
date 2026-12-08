// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

enum ElapsedTime {
    /// `4:07` below one hour, `1:04:07` from one hour.
    static func string(_ interval: TimeInterval) -> String {
        ClockTime.string(seconds: interval)
    }
}

enum WholeMegabytes {
    /// Whole megabytes, so the speech model reads as 875 MB and not as 875.1 MB.
    static func string(_ bytes: Int64, locale: Locale) -> String {
        let megabytes: Int64 = 1_000_000
        return ((bytes + megabytes / 2) / megabytes * megabytes).formatted(.byteCount(style: .file).locale(locale))
    }
}
