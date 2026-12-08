// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCapture
import LeanMemoCore

/// Lets the coordinator drive the audio recorder without depending on the capture layer.
@MainActor
final class RecorderAdapter: CaptureRecording {
    private let recorder: AudioRecorder

    init(onEvent: @escaping @MainActor (AudioRecorder.Event) -> Void) {
        recorder = AudioRecorder(onEvent: onEvent)
    }

    var levels: (microphone: Float, system: Float) { recorder.levels }
    var elapsed: TimeInterval { recorder.elapsed }
    var isRecording: Bool { recorder.isRecording }

    func requestMicrophoneAccess() async -> Bool {
        await AudioRecorder.requestMicrophoneAccess()
    }

    func start(writingTo url: URL) async throws {
        try await recorder.start(writingTo: url)
    }

    func pause() async { recorder.pause() }
    func resume() async { recorder.resume() }
    func setMicMuted(_ muted: Bool) async { recorder.setMicMuted(muted) }

    func stop() async throws -> TimeInterval {
        try await recorder.stop().duration
    }
}
