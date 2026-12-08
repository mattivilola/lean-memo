// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// How often and how quickly a failed capture rebuild is tried again before the recording is given up.
struct RebuildRetryPolicy {
    let maximumAttempts: Int
    let delay: Duration
    private(set) var failures = 0

    init(maximumAttempts: Int = 10, delay: Duration = .seconds(1)) {
        self.maximumAttempts = maximumAttempts
        self.delay = delay
    }

    /// Counts a failed attempt. Returns true when another attempt is allowed.
    mutating func recordFailure() -> Bool {
        failures += 1
        return failures < maximumAttempts
    }

    mutating func reset() { failures = 0 }
}
