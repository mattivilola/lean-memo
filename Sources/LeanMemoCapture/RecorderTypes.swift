// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum RecorderError: Error, Equatable, Sendable {
    case microphonePermissionDenied
    case noInputDevice
    case tapCreationFailed(String)
    case aggregateCreationFailed(String)
    case writerFailed(String)
    case alreadyRecording
    case notRecording
}

public struct RecordingSummary: Equatable, Sendable {
    /// Length of the written file in seconds.
    public var duration: TimeInterval
    public var droppedFrames: Int

    public init(duration: TimeInterval, droppedFrames: Int) {
        self.duration = duration
        self.droppedFrames = droppedFrames
    }
}
