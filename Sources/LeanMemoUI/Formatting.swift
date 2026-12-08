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
