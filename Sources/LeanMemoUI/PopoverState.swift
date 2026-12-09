// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

public struct PopoverState: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case disabled
        case idle(autoRecord: Bool)
        case detected(app: String)
        /// `app` is nil for a note.
        case recording(app: String?, isMicrophoneMuted: Bool)
        case paused
        /// The official build has no licence yet: nothing can be recorded.
        case unlicensed
    }

    /// Display strings for the global shortcuts, shown in tooltips.
    public struct Shortcuts: Equatable, Sendable {
        public var toggleNote: String?
        public var pause: String?
        public var muteMicrophone: String?
        public var screenshot: String?

        public init(toggleNote: String? = nil, pause: String? = nil, muteMicrophone: String? = nil, screenshot: String? = nil) {
            self.toggleNote = toggleNote
            self.pause = pause
            self.muteMicrophone = muteMicrophone
            self.screenshot = screenshot
        }
    }

    public var status: Status
    /// The app of a call that is live but not being recorded.
    public var liveCall: String?
    /// The call being recorded has ended, and the recording stops in a moment unless the call comes back.
    public var callEnded: Bool
    public var attention: [AttentionItem]
    public var sessions: [SessionRowState]
    public var shortcuts: Shortcuts
    /// Recordings wait for transcripts and the speech model is not downloaded.
    public var needsSpeechModel: Bool
    public var updates: UpdateStatus
    /// Lean Memo takes screenshots by itself during the recording that is running.
    public var automaticScreenshots: AutomaticScreenshotsStatus

    public init(
        status: Status, liveCall: String? = nil, callEnded: Bool = false, attention: [AttentionItem] = [], sessions: [SessionRowState] = [],
        shortcuts: Shortcuts = Shortcuts(), needsSpeechModel: Bool = false, updates: UpdateStatus = UpdateStatus(canCheck: false),
        automaticScreenshots: AutomaticScreenshotsStatus = .off
    ) {
        self.status = status
        self.liveCall = liveCall
        self.callEnded = callEnded
        self.attention = attention
        self.sessions = sessions
        self.shortcuts = shortcuts
        self.needsSpeechModel = needsSpeechModel
        self.updates = updates
        self.automaticScreenshots = automaticScreenshots
    }
}

/// Where a recording is on its way to a transcript. A recording without one, or with a finished one, shows nothing.
public enum TranscriptRowState: Equatable, Sendable {
    case none
    case waiting
    case transcribing(percent: Int)
    case failed
}

public struct SessionRowState: Equatable, Identifiable, Sendable {
    public var id: Int64
    public var title: String
    public var startedAt: Date
    /// Nil while the session is being recorded.
    public var duration: TimeInterval?
    public var isInterrupted: Bool
    public var transcript: TranscriptRowState

    public init(
        id: Int64, title: String, startedAt: Date, duration: TimeInterval?, isInterrupted: Bool = false,
        transcript: TranscriptRowState = .none
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.duration = duration
        self.isInterrupted = isInterrupted
        self.transcript = transcript
    }

    /// `progress` is how far the running transcript has come, 0 to 1, when this session is the one being transcribed.
    public init?(_ session: Session, progress: Double? = nil) {
        guard let id = session.id else { return nil }
        let transcript: TranscriptRowState
        switch session.transcriptStatus {
        case .none, .done: transcript = .none
        case .pending: transcript = .waiting
        case .running: transcript = progress.map { .transcribing(percent: Int((min(max($0, 0), 1) * 100).rounded())) } ?? .waiting
        case .failed: transcript = .failed
        }
        self.init(
            id: id, title: session.title, startedAt: session.startedAt,
            duration: session.endedAt.map { $0.timeIntervalSince(session.startedAt) },
            isInterrupted: session.status == .interrupted, transcript: transcript)
    }
}

public struct PopoverActions {
    public var startNote: () -> Void
    public var recordLiveCall: () -> Void
    public var stop: () -> Void
    public var pause: () -> Void
    public var resume: () -> Void
    public var toggleMicrophoneMute: () -> Void
    public var turnOn: () -> Void
    public var turnOff: () -> Void
    public var quit: () -> Void
    public var openRecordingsFolder: () -> Void
    public var openPrivacySettings: (AttentionItem) -> Void
    public var showSettings: () -> Void
    public var showFolderSetting: () -> Void
    public var showStorageSetting: () -> Void
    public var dismiss: (AttentionItem) -> Void
    public var showInFinder: (Int64) -> Void
    public var rename: (Int64, String) -> Void
    public var delete: (Int64) -> Void
    public var buyLicense: () -> Void
    public var showLicenseSettings: () -> Void
    public var takeScreenshot: () -> Void
    public var retryTranscript: (Int64) -> Void
    public var showTranscriptionSettings: () -> Void
    public var dismissSpeechModelPrompt: () -> Void
    public var showLibrary: () -> Void
    public var showSession: (Int64) -> Void
    public var checkForUpdates: () -> Void
    public var toggleAutomaticScreenshots: () -> Void

    public init(
        startNote: @escaping () -> Void, recordLiveCall: @escaping () -> Void, stop: @escaping () -> Void,
        pause: @escaping () -> Void, resume: @escaping () -> Void, toggleMicrophoneMute: @escaping () -> Void,
        turnOn: @escaping () -> Void, turnOff: @escaping () -> Void, quit: @escaping () -> Void,
        openRecordingsFolder: @escaping () -> Void, openPrivacySettings: @escaping (AttentionItem) -> Void,
        showSettings: @escaping () -> Void, showFolderSetting: @escaping () -> Void,
        showStorageSetting: @escaping () -> Void, dismiss: @escaping (AttentionItem) -> Void,
        showInFinder: @escaping (Int64) -> Void, rename: @escaping (Int64, String) -> Void,
        delete: @escaping (Int64) -> Void, buyLicense: @escaping () -> Void, showLicenseSettings: @escaping () -> Void,
        takeScreenshot: @escaping () -> Void, retryTranscript: @escaping (Int64) -> Void,
        showTranscriptionSettings: @escaping () -> Void, dismissSpeechModelPrompt: @escaping () -> Void,
        showLibrary: @escaping () -> Void, showSession: @escaping (Int64) -> Void,
        checkForUpdates: @escaping () -> Void, toggleAutomaticScreenshots: @escaping () -> Void
    ) {
        self.startNote = startNote
        self.recordLiveCall = recordLiveCall
        self.stop = stop
        self.pause = pause
        self.resume = resume
        self.toggleMicrophoneMute = toggleMicrophoneMute
        self.turnOn = turnOn
        self.turnOff = turnOff
        self.quit = quit
        self.openRecordingsFolder = openRecordingsFolder
        self.openPrivacySettings = openPrivacySettings
        self.showSettings = showSettings
        self.showFolderSetting = showFolderSetting
        self.showStorageSetting = showStorageSetting
        self.dismiss = dismiss
        self.showInFinder = showInFinder
        self.rename = rename
        self.delete = delete
        self.buyLicense = buyLicense
        self.showLicenseSettings = showLicenseSettings
        self.takeScreenshot = takeScreenshot
        self.retryTranscript = retryTranscript
        self.showTranscriptionSettings = showTranscriptionSettings
        self.dismissSpeechModelPrompt = dismissSpeechModelPrompt
        self.showLibrary = showLibrary
        self.showSession = showSession
        self.checkForUpdates = checkForUpdates
        self.toggleAutomaticScreenshots = toggleAutomaticScreenshots
    }
}
