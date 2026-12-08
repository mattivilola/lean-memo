// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import Observation

extension CapturePhase {
    /// A countdown, a recording or a pause: the library must not be touched.
    var isCapturing: Bool {
        switch self {
        case .countdown, .recording, .paused: true
        case .disabled, .idle: false
        }
    }
}

/// Everything the settings panes and the popover's shortcut tooltips show, and what they ask for.
/// `revision` changes whenever the settings change, so views that read it update.
@MainActor @Observable
final class SettingsModel {
    private static let websiteURL = URL(string: "https://leanmemo.com")
    private static let sourceURL = URL(string: "https://github.com/mattivilola/lean-memo")

    private(set) var revision = 0
    private(set) var unavailableHotkeys: Set<HotkeyAction> = []

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let coordinator: CaptureCoordinator
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let commands: AppCommands
    @ObservationIgnored private let hotkeys: GlobalHotKeys
    @ObservationIgnored private let openAtLogin: OpenAtLogin
    @ObservationIgnored private let folderChange: FolderChange
    @ObservationIgnored private let transcription: TranscriptionService
    @ObservationIgnored private var isRecordingShortcut = false
    @ObservationIgnored private let catalog = MeetingAppCatalog.standard

    init(
        settings: AppSettings, coordinator: CaptureCoordinator, library: Library, commands: AppCommands, hotkeys: GlobalHotKeys,
        openAtLogin: OpenAtLogin, folderChange: FolderChange, transcription: TranscriptionService
    ) {
        self.settings = settings
        self.coordinator = coordinator
        self.library = library
        self.commands = commands
        self.hotkeys = hotkeys
        self.openAtLogin = openAtLogin
        self.folderChange = folderChange
        self.transcription = transcription
    }

    /// Call after any change to the settings: the shortcuts are registered again and the views update.
    func settingsChanged() {
        unavailableHotkeys = Set(hotkeys.apply(settings.hotkeys).keys)
        revision += 1
    }

    // MARK: Popover

    var popoverShortcuts: PopoverState.Shortcuts {
        _ = revision
        func display(_ action: HotkeyAction) -> String? {
            guard !unavailableHotkeys.contains(action) else { return nil }
            return settings.hotkeys[action].map(HotkeyDisplay.string(for:))
        }
        return PopoverState.Shortcuts(toggleNote: display(.toggleNote), pause: display(.pause), muteMicrophone: display(.muteMic))
    }

    var autoRecordMeetings: Bool {
        _ = revision
        return settings.autoRecordMeetings
    }

    // MARK: Panes

    var generalState: GeneralPaneState {
        _ = revision
        return GeneralPaneState(isEnabled: settings.isEnabled, openAtLogin: openAtLogin.state, recordingPill: settings.recordingPill)
    }

    var generalActions: GeneralPaneActions {
        GeneralPaneActions(
            setEnabled: { [commands] in commands.setEnabled($0) },
            setOpenAtLogin: { [openAtLogin] in openAtLogin.set($0) },
            setRecordingPill: { [settings] in settings.recordingPill = $0 },
            openLoginItemsSettings: { [openAtLogin] in openAtLogin.openSystemSettings() },
            appeared: { [openAtLogin] in openAtLogin.refresh() })
    }

    func refreshLoginItem() {
        openAtLogin.refresh()
    }

    var meetingsState: MeetingsPaneState {
        _ = revision
        let disabled = settings.disabledMeetingAppIDs
        return MeetingsPaneState(
            autoRecord: settings.autoRecordMeetings,
            apps: catalog.apps.map { MeetingAppState(id: $0.id, name: $0.displayName, icon: Self.icon(for: $0), isEnabled: !disabled.contains($0.id)) })
    }

    var meetingsActions: MeetingsPaneActions {
        MeetingsPaneActions(
            setAutoRecord: { [settings] in settings.autoRecordMeetings = $0 },
            setAppEnabled: { [settings] id, isEnabled in
                var disabled = settings.disabledMeetingAppIDs
                if isEnabled { disabled.remove(id) } else { disabled.insert(id) }
                settings.disabledMeetingAppIDs = disabled
            })
    }

    var recordingState: RecordingPaneState {
        _ = revision
        let root = library.storage.root
        return RecordingPaneState(
            folderPath: root.path, isCloudSynced: StorageLocation.isCloudSynced(root),
            canChangeFolder: !coordinator.phase.isCapturing && !folderChange.isBusy, isMoving: folderChange.isMoving,
            retention: settings.audioRetention, consentLanguage: settings.consentLineLanguage,
            customConsentLine: settings.customConsentLine ?? "", effectiveConsentLine: settings.effectiveConsentLine)
    }

    var recordingActions: RecordingPaneActions {
        RecordingPaneActions(
            changeFolder: { [folderChange] in Task { await folderChange.run() } },
            showFolderInFinder: { [commands] in commands.openRecordingsFolder() },
            setRetention: { [settings] in settings.audioRetention = $0 },
            setConsentLanguage: { [settings] in settings.consentLineLanguage = $0 },
            setCustomConsentLine: { [settings] in settings.customConsentLine = $0.isEmpty ? nil : $0 },
            copyConsentLine: { [commands] in commands.copyConsentLine() })
    }

    var transcriptionState: TranscriptionPaneState {
        _ = revision
        let installer = transcription.installer
        return TranscriptionPaneState(
            modelName: installer.displayName, modelBytes: installer.totalBytes, model: installer.status, failure: installer.failure,
            language: settings.transcriptionLanguage, vocabulary: settings.transcriptionVocabulary, activity: transcription.activity)
    }

    var transcriptionActions: TranscriptionPaneActions {
        TranscriptionPaneActions(
            download: { [transcription] in transcription.installer.download() },
            cancelDownload: { [transcription] in transcription.installer.cancel() },
            deleteModel: { [transcription] in transcription.installer.delete() },
            setLanguage: { [settings] in settings.transcriptionLanguage = $0 },
            setVocabulary: { [settings] in settings.transcriptionVocabulary = $0 })
    }

    var shortcutsState: ShortcutsPaneState {
        _ = revision
        return ShortcutsPaneState(bindings: settings.hotkeys, unavailable: unavailableHotkeys)
    }

    var shortcutsActions: ShortcutsPaneActions {
        ShortcutsPaneActions(
            setHotkey: { [self] in setHotkey($1, for: $0) },
            setRecording: { [self] in
                isRecordingShortcut = $0
                hotkeys.setSuspended($0)
            },
            restoreDefaults: { [settings] in settings.hotkeys = Hotkey.defaults })
    }

    /// Saves a recorded shortcut, or says why it was refused. A shortcut the system refuses is not saved.
    func setHotkey(_ hotkey: Hotkey, for action: HotkeyAction) -> ShortcutRejection? {
        var bindings = settings.hotkeys
        if let rejection = ShortcutRejection.validating(hotkey, for: action, among: bindings) { return rejection }
        bindings[action] = hotkey
        hotkeys.setSuspended(false)
        defer { if isRecordingShortcut { hotkeys.setSuspended(true) } }
        guard hotkeys.apply(bindings)[action] == nil else {
            hotkeys.apply(settings.hotkeys)
            return .unavailable
        }
        settings.hotkeys = bindings
        return nil
    }

    var aboutState: AboutPaneState {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)?.description
        let build = info?["CFBundleVersion"] as? String
        let acknowledgements = Bundle.main.url(forResource: "Acknowledgements", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return AboutPaneState(
            version: version ?? L10n.string("about.development"), build: build == version ? nil : build, acknowledgements: acknowledgements)
    }

    var aboutActions: AboutPaneActions {
        AboutPaneActions(
            openWebsite: { if let url = Self.websiteURL { NSWorkspace.shared.open(url) } },
            openSourceCode: { if let url = Self.sourceURL { NSWorkspace.shared.open(url) } })
    }

    private static func icon(for app: MeetingApp) -> NSImage {
        for prefix in app.bundleIDPrefixes {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: prefix) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}

extension ShortcutRejection {
    /// Why `hotkey` cannot be the shortcut for `action`, judged without asking the system.
    static func validating(_ hotkey: Hotkey, for action: HotkeyAction, among bindings: [HotkeyAction: Hotkey]) -> ShortcutRejection? {
        guard hotkey.isValid else { return .needsModifier }
        if let other = HotkeyAction.allCases.first(where: { $0 != action && bindings[$0] == hotkey }) { return .conflict(other) }
        return nil
    }
}
