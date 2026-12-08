// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCapture

struct RecordOptions {
    var seconds: Double
    var output: URL
    var muteAt: Double?
    var pauseAt: Double?
    var resumeAt: Double?
}

@MainActor
func record(_ options: RecordOptions) async throws {
    let recorder = AudioRecorder { event in print("\(timestamp()) event: \(event)") }
    let interrupted = Interruption()
    try await recorder.start(writingTo: options.output)
    print("\(timestamp()) recording to \(options.output.path)")

    var pending: [(at: Double, label: String, run: () -> Void)] = []
    if let at = options.muteAt { pending.append((at, "mute microphone", { recorder.setMicMuted(true) })) }
    if let at = options.pauseAt { pending.append((at, "pause", { recorder.pause() })) }
    if let at = options.resumeAt { pending.append((at, "resume", { recorder.resume() })) }
    pending.sort { $0.at < $1.at }

    let clock = ContinuousClock()
    let start = clock.now
    var lastReport = -1
    while recorder.isRecording, !interrupted.isSet {
        let components = start.duration(to: clock.now).components
        let elapsed = Double(components.seconds) + Double(components.attoseconds) / 1e18
        if elapsed >= options.seconds { break }
        while let next = pending.first, next.at <= elapsed {
            print("\(timestamp()) \(next.label)")
            next.run()
            pending.removeFirst()
        }
        if Int(elapsed) != lastReport {
            lastReport = Int(elapsed)
            let levels = recorder.levels
            print(String(format: "%@ t=%ds file=%.1fs mic peak %.3f  system peak %.3f", timestamp(), lastReport, recorder.elapsed, levels.microphone, levels.system))
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    guard recorder.isRecording else { throw ProbeError("recording stopped by itself") }
    let summary = try await recorder.stop()
    print(String(format: "%@ done: file duration %.2fs, dropped frames %d", timestamp(), summary.duration, summary.droppedFrames))
}

/// Set by SIGINT or SIGTERM so the recording is finalised instead of being cut off.
@MainActor
final class Interruption {
    private(set) var isSet = false
    private var sources: [any DispatchSourceSignal] = []

    init() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.isSet = true } }
            source.resume()
            sources.append(source)
        }
    }
}
