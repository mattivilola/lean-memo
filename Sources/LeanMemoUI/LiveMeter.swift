// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Observation

/// What the recording looks like right now. The app updates it only while a view that shows it is visible.
@MainActor @Observable
public final class LiveMeter {
    public private(set) var elapsed: TimeInterval
    public private(set) var microphoneLevel: Float
    public private(set) var systemLevel: Float

    public init(elapsed: TimeInterval = 0, microphoneLevel: Float = 0, systemLevel: Float = 0) {
        self.elapsed = elapsed
        self.microphoneLevel = microphoneLevel
        self.systemLevel = systemLevel
    }

    /// Levels are peaks from 0 to 1: they rise at once and fall smoothly.
    public func update(elapsed: TimeInterval, microphone: Float, system: Float) {
        self.elapsed = elapsed
        microphoneLevel = Self.smoothed(previous: microphoneLevel, new: microphone)
        systemLevel = Self.smoothed(previous: systemLevel, new: system)
    }

    public func reset() {
        elapsed = 0
        microphoneLevel = 0
        systemLevel = 0
    }

    static func smoothed(previous: Float, new: Float) -> Float {
        let clamped = min(max(new, 0), 1)
        return clamped >= previous ? clamped : max(clamped, previous * 0.85)
    }

    /// Position on a bar from 0 to 1, on a decibel scale with a floor of -50 dB.
    static func barFraction(for level: Float) -> Double {
        guard level > 0 else { return 0 }
        return Double(min(max((20 * log10(level) + 50) / 50, 0), 1))
    }
}
