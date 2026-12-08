// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// One-shot main-run-loop timers for the capture coordinator.
@MainActor
final class TimerScheduler: CaptureScheduling {
    private var timers: [CaptureTimerID: Timer] = [:]

    func schedule(_ id: CaptureTimerID, at date: Date, fire: @escaping @MainActor () -> Void) {
        cancel(id)
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timers[id] = nil
                fire()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        timers[id] = timer
    }

    func cancel(_ id: CaptureTimerID) {
        timers.removeValue(forKey: id)?.invalidate()
    }
}
