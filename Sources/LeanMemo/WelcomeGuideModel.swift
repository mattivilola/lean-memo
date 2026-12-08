// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import LeanMemoUI
import Observation

/// What the welcome guide shows and what its buttons do. It reads and changes the settings through the same models and
/// commands as the Settings window, so the two always agree.
@MainActor @Observable
final class WelcomeGuideModel {
    private(set) var flow: WelcomeFlow

    /// Called when the person leaves the guide with Skip for now or Done.
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored private let settingsModel: SettingsModel
    @ObservationIgnored private let commands: AppCommands
    @ObservationIgnored private let system: WelcomeSystemModel

    init(flow: WelcomeFlow, settingsModel: SettingsModel, commands: AppCommands, system: WelcomeSystemModel) {
        self.flow = flow
        self.settingsModel = settingsModel
        self.commands = commands
        self.system = system
        // A message from an earlier visit to Settings → Licence does not belong in the guide.
        settingsModel.licenseActions.appeared()
    }

    var state: WelcomeGuideState {
        let recording = settingsModel.recordingState
        let shortcuts = settingsModel.popoverShortcuts
        return WelcomeGuideState(
            flow: flow, permissions: system.permissions,
            folder: WelcomeFolderState(
                folderPath: recording.folderPath, isCloudSynced: recording.isCloudSynced, canChangeFolder: recording.canChangeFolder,
                isMoving: recording.isMoving, fileVault: system.fileVault),
            model: settingsModel.transcriptionState,
            calls: WelcomeCallsState(autoRecord: settingsModel.autoRecordMeetings, consentLine: recording.effectiveConsentLine),
            openAtLogin: settingsModel.generalState.openAtLogin, updates: settingsModel.generalState.updates,
            shortcuts: [
                WelcomeShortcut(action: .toggleNote, display: shortcuts.toggleNote),
                WelcomeShortcut(action: .pause, display: shortcuts.pause),
                WelcomeShortcut(action: .muteMic, display: shortcuts.muteMicrophone),
                WelcomeShortcut(action: .screenshot, display: shortcuts.screenshot),
            ],
            license: settingsModel.licenseState)
    }

    var actions: WelcomeGuideActions {
        let recording = settingsModel.recordingActions
        let general = settingsModel.generalActions
        return WelcomeGuideActions(
            back: { [self] in flow.retreat() }, next: { [self] in flow.advance() }, close: { [self] in close() },
            permissions: WelcomePermissionsActions(
                allowMicrophone: { [system] in Task { await system.allowMicrophone() } },
                allowSystemAudio: { [system] in Task { await system.allowSystemAudio() } },
                allowScreenRecording: { [commands] in commands.openScreenRecordingSettings() },
                openMicrophoneSettings: { [commands] in commands.openPrivacySettings(for: .microphonePermission) },
                openSystemAudioSettings: { [commands] in commands.openPrivacySettings(for: .systemAudioSilent) }),
            changeFolder: recording.changeFolder, showFolderInFinder: recording.showFolderInFinder,
            openFileVaultSettings: { [commands] in commands.openFileVaultSettings() },
            transcription: settingsModel.transcriptionActions,
            setAutoRecord: settingsModel.meetingsActions.setAutoRecord, copyConsentLine: recording.copyConsentLine,
            setOpenAtLogin: general.setOpenAtLogin, openLoginItemsSettings: general.openLoginItemsSettings,
            setAutomaticUpdates: general.setAutomaticUpdates,
            showShortcutSettings: { [commands] in commands.showSettings(.shortcuts) },
            license: settingsModel.licenseActions, refresh: { [self] in refresh() })
    }

    /// The guide opened, or the app became active again.
    func refresh() {
        settingsModel.refreshLoginItem()
        Task { await system.refresh() }
    }
}
