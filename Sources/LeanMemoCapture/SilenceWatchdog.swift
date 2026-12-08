// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Detects a system-audio tap that stays digitally silent while another process renders audio, which
/// is how a missing System Audio Recording permission shows up (zeros, no error).
/// Fed once per second with the highest tap sample of that second.
struct SilenceWatchdog {
    private let threshold: Int
    private let isOtherProcessRendering: () -> Bool
    private var silentSeconds = 0
    private var isSilent = false

    init(threshold: Int = 5, isOtherProcessRendering: @escaping () -> Bool) {
        self.threshold = threshold
        self.isOtherProcessRendering = isOtherProcessRendering
    }

    /// Returns the new state when it changed.
    mutating func observe(systemPeak: Float) -> Bool? {
        if systemPeak != 0 {
            silentSeconds = 0
            return clear()
        }
        guard isOtherProcessRendering() else {
            silentSeconds = 0
            return nil
        }
        silentSeconds += 1
        guard silentSeconds >= threshold, !isSilent else { return nil }
        isSilent = true
        return true
    }

    /// Forgets the running count, for periods in which no audio is expected (pause, rebuild).
    mutating func interrupt() { silentSeconds = 0 }

    private mutating func clear() -> Bool? {
        guard isSilent else { return nil }
        isSilent = false
        return false
    }
}
