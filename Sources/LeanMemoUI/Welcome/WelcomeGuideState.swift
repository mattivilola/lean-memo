// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore

/// What the person has told System Settings about the permissions Lean Memo asks for in the guide.
public struct WelcomePermissionsState: Equatable, Sendable {
    /// macOS cannot report this permission, so the guide only knows whether it has asked.
    public enum SystemAudio: Equatable, Sendable {
        case notAsked
        /// The one-second test capture runs.
        case asking
        case asked
        /// The test capture could not run. macOS asks the first time a call is recorded.
        case unavailable
    }

    public var microphone: PermissionStatus
    public var systemAudio: SystemAudio
    public var screenRecording: PermissionStatus

    public init(microphone: PermissionStatus, systemAudio: SystemAudio, screenRecording: PermissionStatus) {
        self.microphone = microphone
        self.systemAudio = systemAudio
        self.screenRecording = screenRecording
    }
}

public enum FileVaultState: Equatable, Sendable {
    /// macOS did not say, so the guide says nothing.
    case unknown, on, off
}

public struct WelcomeFolderState: Equatable, Sendable {
    public var folderPath: String
    public var isCloudSynced: Bool
    public var canChangeFolder: Bool
    public var isMoving: Bool
    public var fileVault: FileVaultState

    public init(folderPath: String, isCloudSynced: Bool, canChangeFolder: Bool, isMoving: Bool, fileVault: FileVaultState) {
        self.folderPath = folderPath
        self.isCloudSynced = isCloudSynced
        self.canChangeFolder = canChangeFolder
        self.isMoving = isMoving
        self.fileVault = fileVault
    }
}

public struct WelcomeCallsState: Equatable, Sendable {
    public var autoRecord: Bool
    public var consentLine: String

    public init(autoRecord: Bool, consentLine: String) {
        self.autoRecord = autoRecord
        self.consentLine = consentLine
    }
}

public struct WelcomeShortcut: Equatable, Sendable {
    public var action: HotkeyAction
    /// The shortcut as the person types it, or nil when the system refused it.
    public var display: String?

    public init(action: HotkeyAction, display: String?) {
        self.action = action
        self.display = display
    }
}

public struct WelcomeGuideState: Equatable, Sendable {
    public var flow: WelcomeFlow
    public var permissions: WelcomePermissionsState
    public var folder: WelcomeFolderState
    /// The speech model and the language, as the Transcription pane shows them.
    public var model: TranscriptionPaneState
    public var calls: WelcomeCallsState
    public var openAtLogin: OpenAtLoginState
    /// The switch is shown only in a build that has an updater.
    public var updates: AutomaticUpdatesState
    public var shortcuts: [WelcomeShortcut]
    public var license: LicensePaneState

    public init(
        flow: WelcomeFlow, permissions: WelcomePermissionsState, folder: WelcomeFolderState, model: TranscriptionPaneState,
        calls: WelcomeCallsState, openAtLogin: OpenAtLoginState, updates: AutomaticUpdatesState, shortcuts: [WelcomeShortcut],
        license: LicensePaneState
    ) {
        self.flow = flow
        self.permissions = permissions
        self.folder = folder
        self.model = model
        self.calls = calls
        self.openAtLogin = openAtLogin
        self.updates = updates
        self.shortcuts = shortcuts
        self.license = license
    }

    /// The shortcut that starts a note, for the last step.
    var noteShortcut: String? {
        shortcuts.first { $0.action == .toggleNote }?.display
    }
}

public struct WelcomePermissionsActions {
    public var allowMicrophone: () -> Void
    public var allowSystemAudio: () -> Void
    public var allowScreenRecording: () -> Void
    public var openMicrophoneSettings: () -> Void
    public var openSystemAudioSettings: () -> Void

    public init(
        allowMicrophone: @escaping () -> Void, allowSystemAudio: @escaping () -> Void, allowScreenRecording: @escaping () -> Void,
        openMicrophoneSettings: @escaping () -> Void, openSystemAudioSettings: @escaping () -> Void
    ) {
        self.allowMicrophone = allowMicrophone
        self.allowSystemAudio = allowSystemAudio
        self.allowScreenRecording = allowScreenRecording
        self.openMicrophoneSettings = openMicrophoneSettings
        self.openSystemAudioSettings = openSystemAudioSettings
    }
}

public struct WelcomeGuideActions {
    public var back: () -> Void
    public var next: () -> Void
    /// Closes the guide: Skip for now, and Done on the last step.
    public var close: () -> Void
    public var permissions: WelcomePermissionsActions
    public var changeFolder: () -> Void
    public var showFolderInFinder: () -> Void
    public var openFileVaultSettings: () -> Void
    public var transcription: TranscriptionPaneActions
    public var setAutoRecord: (Bool) -> Void
    public var copyConsentLine: () -> Void
    public var setOpenAtLogin: (Bool) -> Void
    public var openLoginItemsSettings: () -> Void
    public var setAutomaticUpdates: (Bool) -> Void
    public var showShortcutSettings: () -> Void
    public var license: LicensePaneActions
    /// The guide appeared, or the app became active again: what the system says may have changed.
    public var refresh: () -> Void

    public init(
        back: @escaping () -> Void, next: @escaping () -> Void, close: @escaping () -> Void, permissions: WelcomePermissionsActions,
        changeFolder: @escaping () -> Void, showFolderInFinder: @escaping () -> Void, openFileVaultSettings: @escaping () -> Void,
        transcription: TranscriptionPaneActions, setAutoRecord: @escaping (Bool) -> Void, copyConsentLine: @escaping () -> Void,
        setOpenAtLogin: @escaping (Bool) -> Void, openLoginItemsSettings: @escaping () -> Void,
        setAutomaticUpdates: @escaping (Bool) -> Void, showShortcutSettings: @escaping () -> Void, license: LicensePaneActions, refresh: @escaping () -> Void
    ) {
        self.back = back
        self.next = next
        self.close = close
        self.permissions = permissions
        self.changeFolder = changeFolder
        self.showFolderInFinder = showFolderInFinder
        self.openFileVaultSettings = openFileVaultSettings
        self.transcription = transcription
        self.setAutoRecord = setAutoRecord
        self.copyConsentLine = copyConsentLine
        self.setOpenAtLogin = setOpenAtLogin
        self.openLoginItemsSettings = openLoginItemsSettings
        self.setAutomaticUpdates = setAutomaticUpdates
        self.showShortcutSettings = showShortcutSettings
        self.license = license
        self.refresh = refresh
    }
}
