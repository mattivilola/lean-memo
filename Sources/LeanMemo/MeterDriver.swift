// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoUI

/// Feeds the live meter at about 15 Hz, and only while a view that shows it is visible.
@MainActor
final class MeterDriver {
    enum Viewer { case popover, indicator }

    let meter = LiveMeter()
    private let recorder: RecorderAdapter
    private var viewers: Set<Viewer> = []
    private var isPaused = false
    private var timer: Timer?

    init(recorder: RecorderAdapter) {
        self.recorder = recorder
    }

    func setVisible(_ isVisible: Bool, for viewer: Viewer) {
        if isVisible { viewers.insert(viewer) } else { viewers.remove(viewer) }
        updateTimer()
    }

    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        updateTimer()
    }

    private func updateTimer() {
        let shouldRun = !viewers.isEmpty && !isPaused
        if shouldRun, timer == nil {
            sample()
            let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !shouldRun {
            if !viewers.isEmpty { sample() }
            timer?.invalidate()
            timer = nil
        }
    }

    private func sample() {
        guard recorder.isRecording else {
            meter.reset()
            return
        }
        let levels = recorder.levels
        meter.update(elapsed: recorder.elapsed, microphone: levels.microphone, system: levels.system)
    }
}
