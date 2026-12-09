// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum SessionOrigin: Equatable, Sendable {
    case meeting(MeetingCandidate)
    case note
}

public struct ActiveCapture: Equatable, Sendable {
    public var origin: SessionOrigin
    public var startedAt: Date
    public var isMicMuted: Bool
    /// Set while a meeting's mic use has ended and we wait before stopping.
    public var graceDeadline: Date?

    public init(origin: SessionOrigin, startedAt: Date, isMicMuted: Bool = false, graceDeadline: Date? = nil) {
        self.origin = origin
        self.startedAt = startedAt
        self.isMicMuted = isMicMuted
        self.graceDeadline = graceDeadline
    }
}

public enum CapturePhase: Equatable, Sendable {
    case disabled, idle
    case countdown(MeetingCandidate, deadline: Date)
    case recording(ActiveCapture)
    case paused(ActiveCapture)
}

public enum CaptureTimer: Equatable, Sendable { case countdown, grace }

public enum CaptureEvent: Equatable, Sendable {
    case setEnabled(Bool)
    case meetingStarted(MeetingCandidate), meetingEnded
    case timerFired(CaptureTimer)
    case skip
    case neverRecordApp
    case startNote, stop, pause, resume, toggleMicMute
    /// Record the call that is live but not being recorded (auto-record off, skipped or stopped).
    case recordLiveMeeting
    case recorderFailed
}

public enum CaptureEffect: Equatable, Sendable {
    case showBanner(MeetingCandidate, deadline: Date), hideBanner
    case schedule(CaptureTimer, at: Date), cancel(CaptureTimer)
    case startRecording(SessionOrigin, startedAt: Date)
    case stopRecording(endedAt: Date)
    case pauseRecording(at: Date), resumeRecording(at: Date)
    case setMicMuted(Bool, at: Date)
    case excludeApp(appID: String)
    case recordingFailed
}

/// The single source of truth for what is being recorded.
public struct CaptureStateMachine: Equatable, Sendable {
    public private(set) var phase: CapturePhase
    /// What the detector currently reports.
    public private(set) var liveMeeting: MeetingCandidate?
    /// No automatic start for this meeting until it ends.
    public private(set) var suppressedMeeting: MeetingCandidate?

    public static let countdown: TimeInterval = 5
    /// The wait after a call's app lets go of the microphone, so that a short gap such as a change of microphone does not end the recording.
    public static let grace: TimeInterval = 10

    public init(isEnabled: Bool) {
        phase = isEnabled ? .idle : .disabled
    }

    public mutating func handle(_ event: CaptureEvent, autoRecord: Bool, now: Date) -> [CaptureEffect] {
        switch event {
        case .setEnabled(let enabled):
            return setEnabled(enabled, autoRecord: autoRecord, now: now)
        case .meetingStarted(let meeting):
            return meetingStarted(meeting, autoRecord: autoRecord, now: now)
        case .meetingEnded:
            return meetingEnded(now: now)
        case .timerFired(.countdown):
            guard case .countdown(let meeting, _) = phase else { return [] }
            return [.hideBanner] + beginRecording(.meeting(meeting), now: now)
        case .timerFired(.grace):
            guard let capture = activeCapture, capture.graceDeadline != nil else { return [] }
            phase = .idle
            return [.stopRecording(endedAt: now)]
        case .skip:
            return skip(excluding: false)
        case .neverRecordApp:
            return skip(excluding: true)
        case .startNote:
            switch phase {
            case .idle:
                return beginRecording(.note, now: now)
            case .countdown(let meeting, _):
                return [.hideBanner, .cancel(.countdown)] + beginRecording(.meeting(meeting), now: now)
            default:
                return []
            }
        case .recordLiveMeeting:
            guard phase == .idle, let meeting = liveMeeting else { return [] }
            suppressedMeeting = nil
            return beginRecording(.meeting(meeting), now: now)
        case .stop:
            guard let capture = activeCapture else { return [] }
            return endCapture(capture, effect: .stopRecording(endedAt: now))
        case .recorderFailed:
            guard let capture = activeCapture else { return [] }
            return endCapture(capture, effect: .recordingFailed)
        case .pause:
            guard case .recording(let capture) = phase else { return [] }
            phase = .paused(capture)
            return [.pauseRecording(at: now)]
        case .resume:
            guard case .paused(let capture) = phase else { return [] }
            phase = .recording(capture)
            return [.resumeRecording(at: now)]
        case .toggleMicMute:
            guard case .recording(var capture) = phase else { return [] }
            capture.isMicMuted.toggle()
            phase = .recording(capture)
            return [.setMicMuted(capture.isMicMuted, at: now)]
        }
    }

    private var activeCapture: ActiveCapture? {
        switch phase {
        case .recording(let capture), .paused(let capture): capture
        default: nil
        }
    }

    private mutating func setEnabled(_ enabled: Bool, autoRecord: Bool, now: Date) -> [CaptureEffect] {
        if enabled {
            guard phase == .disabled else { return [] }
            phase = .idle
            guard let meeting = liveMeeting else { return [] }
            return meetingStarted(meeting, autoRecord: autoRecord, now: now)
        }
        var effects: [CaptureEffect] = []
        switch phase {
        case .disabled, .idle:
            break
        case .countdown:
            effects = [.hideBanner, .cancel(.countdown)]
        case .recording(let capture), .paused(let capture):
            effects = [.stopRecording(endedAt: now)] + (capture.graceDeadline != nil ? [.cancel(.grace)] : [])
        }
        phase = .disabled
        return effects
    }

    private mutating func meetingStarted(_ meeting: MeetingCandidate, autoRecord: Bool, now: Date) -> [CaptureEffect] {
        liveMeeting = meeting
        switch phase {
        case .disabled:
            return []
        case .idle:
            return beginCountdown(for: meeting, autoRecord: autoRecord, now: now)
        case .countdown(let current, _):
            guard current != meeting else { return [] }
            return [.cancel(.countdown), .hideBanner] + beginCountdown(for: meeting, autoRecord: autoRecord, now: now)
        case .recording(var capture), .paused(var capture):
            guard case .meeting(let recorded) = capture.origin else { return [] }
            if recorded == meeting {
                guard capture.graceDeadline != nil else { return [] }
                capture.graceDeadline = nil
                phase = phase.replacingCapture(capture)
                return [.cancel(.grace)]
            }
            let effects = endCapture(capture, effect: .stopRecording(endedAt: now), suppressLive: false)
            return effects + beginCountdown(for: meeting, autoRecord: autoRecord, now: now)
        }
    }

    private mutating func meetingEnded(now: Date) -> [CaptureEffect] {
        liveMeeting = nil
        suppressedMeeting = nil
        switch phase {
        case .countdown:
            phase = .idle
            return [.hideBanner, .cancel(.countdown)]
        case .recording(var capture), .paused(var capture):
            guard case .meeting = capture.origin, capture.graceDeadline == nil else { return [] }
            let deadline = now.addingTimeInterval(Self.grace)
            capture.graceDeadline = deadline
            phase = phase.replacingCapture(capture)
            return [.schedule(.grace, at: deadline)]
        default:
            return []
        }
    }

    private mutating func skip(excluding: Bool) -> [CaptureEffect] {
        guard case .countdown(let meeting, _) = phase else { return [] }
        phase = .idle
        suppressedMeeting = meeting
        return [.hideBanner, .cancel(.countdown)] + (excluding ? [.excludeApp(appID: meeting.appID)] : [])
    }

    private mutating func beginCountdown(for meeting: MeetingCandidate, autoRecord: Bool, now: Date) -> [CaptureEffect] {
        guard autoRecord, suppressedMeeting != meeting else {
            phase = .idle
            return []
        }
        let deadline = now.addingTimeInterval(Self.countdown)
        phase = .countdown(meeting, deadline: deadline)
        return [.showBanner(meeting, deadline: deadline), .schedule(.countdown, at: deadline)]
    }

    private mutating func beginRecording(_ origin: SessionOrigin, now: Date) -> [CaptureEffect] {
        phase = .recording(ActiveCapture(origin: origin, startedAt: now))
        return [.startRecording(origin, startedAt: now)]
    }

    private mutating func endCapture(_ capture: ActiveCapture, effect: CaptureEffect, suppressLive: Bool = true) -> [CaptureEffect] {
        phase = .idle
        if suppressLive, let live = liveMeeting {
            suppressedMeeting = live
        }
        return [effect] + (capture.graceDeadline != nil ? [.cancel(.grace)] : [])
    }
}

private extension CapturePhase {
    func replacingCapture(_ capture: ActiveCapture) -> CapturePhase {
        switch self {
        case .paused: .paused(capture)
        default: .recording(capture)
        }
    }
}

public enum IndicatorState: Equatable, Sendable {
    case disabled, idle, detected, recording, paused, muted, processing, attention

    public static func indicator(for phase: CapturePhase, needsAttention: Bool, isProcessing: Bool) -> IndicatorState {
        switch phase {
        case .disabled: return .disabled
        case .paused: return .paused
        case .recording(let capture): return capture.isMicMuted ? .muted : .recording
        case .countdown: return .detected
        case .idle:
            if needsAttention { return .attention }
            return isProcessing ? .processing : .idle
        }
    }
}
