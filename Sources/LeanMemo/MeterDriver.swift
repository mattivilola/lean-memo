// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoUI

/// Feeds the live meter at about 15 Hz, and only while a view that shows it is visible.
@MainActor
final class MeterDriver {
    enum Viewer { case popover, indicator }

    let meter = LiveMeter()
    private let recorder: RecorderAdapter
    private var viewers: Set<Viewer> = []
    private var phase: CapturePhase = .idle
    private var timer: Timer?
    var isSampling: Bool { timer?.isValid == true }

    init(recorder: RecorderAdapter) {
        self.recorder = recorder
    }

    func setVisible(_ isVisible: Bool, for viewer: Viewer) {
        if isVisible { viewers.insert(viewer) } else { viewers.remove(viewer) }
        updateTimer()
    }

    func setPhase(_ phase: CapturePhase) {
        guard phase != self.phase else { return }
        self.phase = phase
        switch phase {
        case .idle, .disabled, .countdown: meter.reset()
        case .paused, .recording: break
        }
        updateTimer()
    }

    private func updateTimer() {
        guard case .recording = phase, !viewers.isEmpty else {
            timer?.invalidate()
            timer = nil
            if case .paused = phase, !viewers.isEmpty { sample() }
            return
        }
        if timer == nil {
            sample()
            let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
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
