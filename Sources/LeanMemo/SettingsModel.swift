// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import Observation
import UniformTypeIdentifiers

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
    private(set) var microphone = PermissionStatus.microphone
    private(set) var licenseIsBusy = false
    private(set) var licenseMessage: LicensePaneState.Message?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let coordinator: CaptureCoordinator
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let commands: AppCommands
    @ObservationIgnored private let hotkeys: GlobalHotKeys
    @ObservationIgnored private let openAtLogin: OpenAtLogin
    @ObservationIgnored private let folderChange: FolderChange
    @ObservationIgnored private let license: LicenseManager
    @ObservationIgnored private let flavor: BuildFlavor
    @ObservationIgnored private let storage: StorageModel
    @ObservationIgnored private let transcription: TranscriptionService
    @ObservationIgnored private let updates: Updates
    @ObservationIgnored private let ai: AIConnection
    @ObservationIgnored private let contextAccess: ContextAccess
    @ObservationIgnored private var isRecordingShortcut = false
    @ObservationIgnored private let catalog = MeetingAppCatalog.standard

    init(
        settings: AppSettings, coordinator: CaptureCoordinator, library: Library, commands: AppCommands, hotkeys: GlobalHotKeys,
        openAtLogin: OpenAtLogin, folderChange: FolderChange, license: LicenseManager, flavor: BuildFlavor,
        transcription: TranscriptionService, updates: Updates, ai: AIConnection, contextAccess: ContextAccess
    ) {
        self.settings = settings
        self.coordinator = coordinator
        self.library = library
        self.commands = commands
        self.hotkeys = hotkeys
        self.openAtLogin = openAtLogin
        self.folderChange = folderChange
        self.license = license
        self.flavor = flavor
        storage = StorageModel(library: library)
        self.transcription = transcription
        self.updates = updates
        self.ai = ai
        self.contextAccess = contextAccess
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
        return PopoverState.Shortcuts(
            toggleNote: display(.toggleNote), pause: display(.pause), muteMicrophone: display(.muteMic), screenshot: display(.screenshot))
    }

    var autoRecordMeetings: Bool {
        _ = revision
        return settings.autoRecordMeetings
    }

    /// Lean Memo takes screenshots by itself while a recording runs.
    var automaticScreenshotsAreOn: Bool {
        _ = revision
        return settings.automaticScreenshotsAreOn
    }

    /// What the popover and the recording indicator show about automatic screenshots: off, on, or on hold for this recording.
    func automaticScreenshotsStatus(_ automatic: AutomaticScreenshots) -> AutomaticScreenshotsStatus {
        guard automaticScreenshotsAreOn else { return .off }
        return automatic.isOnHold ? .onHold : .on
    }

    // MARK: Panes

    var generalState: GeneralPaneState {
        _ = revision
        return GeneralPaneState(
            isEnabled: settings.isEnabled, openAtLogin: openAtLogin.state, recordingPill: settings.recordingPill,
            updates: AutomaticUpdatesState(isAvailable: updates.isAvailable, isOn: updates.automaticallyChecks))
    }

    var generalActions: GeneralPaneActions {
        GeneralPaneActions(
            setEnabled: { [commands] in commands.setEnabled($0) },
            setOpenAtLogin: { [openAtLogin] in openAtLogin.set($0) },
            setRecordingPill: { [settings] in settings.recordingPill = $0 },
            setAutomaticUpdates: { [updates] in updates.automaticallyChecks = $0 },
            openLoginItemsSettings: { [openAtLogin] in openAtLogin.openSystemSettings() },
            showWelcomeGuide: { [commands] in commands.showWelcomeGuide() },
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
            apps: catalog.apps.map { MeetingAppState(id: $0.id, name: $0.displayName, icon: Self.icon(for: $0), isEnabled: !disabled.contains($0.id)) },
            useCalendar: calendarState)
    }

    private var calendarState: PermissionSwitchState {
        PermissionSwitchState(isOn: settings.useCalendar, permission: contextAccess.calendar)
    }

    private var locationState: PermissionSwitchState {
        PermissionSwitchState(isOn: settings.saveLocation, permission: contextAccess.location)
    }

    var meetingsActions: MeetingsPaneActions {
        MeetingsPaneActions(
            setAutoRecord: { [settings] in settings.autoRecordMeetings = $0 },
            setAppEnabled: { [settings] id, isEnabled in
                var disabled = settings.disabledMeetingAppIDs
                if isEnabled { disabled.remove(id) } else { disabled.insert(id) }
                settings.disabledMeetingAppIDs = disabled
            },
            setUseCalendar: { [contextAccess] isOn in Task { await contextAccess.setUseCalendar(isOn) } },
            openCalendarSettings: { [commands] in commands.openCalendarSettings() })
    }

    var recordingState: RecordingPaneState {
        _ = revision
        let root = library.storage.root
        return RecordingPaneState(
            folderPath: root.path, isCloudSynced: StorageLocation.isCloudSynced(root),
            canChangeFolder: !coordinator.phase.isCapturing && !folderChange.isBusy, isMoving: folderChange.isMoving,
            consentLanguage: settings.consentLineLanguage, customConsentLine: settings.customConsentLine ?? "", effectiveConsentLine: settings.effectiveConsentLine,
            screenshotAtStart: settings.screenshotAtStart, screenshotInterval: settings.screenshotInterval,
            screenshotOnChange: settings.screenshotOnChange, saveLocation: locationState, aiScreenshotHost: aiScreenshotHost)
    }

    /// Where each screenshot is sent, while an AI that is not on this Mac is connected: the server's host, or the subscription.
    /// The server is read from the endpoint rather than from `connectedAI`, which would read the key from the Keychain every
    /// time the pane is drawn.
    private var aiScreenshotHost: String? {
        if let subscription = ai.subscription { return subscription.sourceHost }
        guard let endpoint = ai.endpoint, !endpoint.isLocal else { return nil }
        return endpoint.host
    }

    var recordingActions: RecordingPaneActions {
        RecordingPaneActions(
            changeFolder: { [folderChange] in Task { await folderChange.run() } },
            showFolderInFinder: { [commands] in commands.openRecordingsFolder() },
            setConsentLanguage: { [settings] in settings.consentLineLanguage = $0 },
            setCustomConsentLine: { [settings] in settings.customConsentLine = $0.isEmpty ? nil : $0 },
            copyConsentLine: { [commands] in commands.copyConsentLine() },
            setScreenshotAtStart: { [settings, commands] in
                settings.screenshotAtStart = $0
                if $0 { commands.allowAutomaticScreenshots() }
            },
            setScreenshotInterval: { [settings, commands] in
                settings.screenshotInterval = $0
                if $0 != .off { commands.allowAutomaticScreenshots() }
            },
            setScreenshotOnChange: { [settings, commands] in
                settings.screenshotOnChange = $0
                if $0 { commands.allowAutomaticScreenshots() }
            },
            setSaveLocation: { [contextAccess] isOn in Task { await contextAccess.setSaveLocation(isOn) } },
            openLocationSettings: { [commands] in commands.openLocationSettings() })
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

    var aiState: AIPaneState {
        _ = revision
        let kind = ai.selected
        return AIPaneState(
            provider: kind, address: settings.aiAddress, model: kind.isSubscription ? settings.subscriptionModel(for: kind) : settings.aiModel,
            isConnected: ai.connectedKind == kind, hasSavedKey: ai.hasSavedKey, models: ai.models, notesAutomatic: settings.aiNotesAutomatic,
            status: ai.status, tool: ai.tool(for: kind), consent: ai.consent)
    }

    var aiActions: AIPaneActions {
        AIPaneActions(
            select: { [ai] in ai.select($0) }, connect: { [ai] in ai.connect($0, address: $1, apiKey: $2, model: $3) },
            confirmConsent: { [ai] in ai.confirmConsent() }, cancelConsent: { [ai] in ai.cancelConsent() },
            disconnect: { [ai] in ai.disconnect() }, setNotesAutomatic: { [settings] in settings.aiNotesAutomatic = $0 },
            chooseTool: { [weak self] in self?.chooseTool(for: $0) }, installTool: { [commands] in commands.openInstallPage(for: $0) },
            copyCommand: { [commands] in commands.copyToPasteboard($0) }, appeared: { [ai] in ai.appeared() })
    }

    private func chooseTool(for kind: AIProviderKind) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // The usual folders of such tools are hidden ones.
        panel.showsHiddenFiles = true
        panel.prompt = L10n.string("folder.choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ai.chooseTool(at: url, for: kind)
    }

    var storageState: StoragePaneState {
        _ = revision
        return storage.state(retention: settings.audioRetention)
    }

    var storageActions: StoragePaneActions {
        StoragePaneActions(
            appeared: { [storage] in storage.appeared() },
            disappeared: { [storage] in storage.disappeared() },
            setAge: { [storage] in storage.setAge($0) },
            cleanUp: { [storage] in storage.cleanUp($0) },
            setRetention: { [settings] in settings.audioRetention = $0 })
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

    // MARK: Privacy

    var privacyState: PrivacyPaneState {
        _ = revision
        return PrivacyPaneState(
            microphone: microphone, systemAudio: .unknown, folderPath: library.storage.root.path,
            flavor: flavor, aiEndpoint: ai.endpoint, aiTool: ai.subscription, location: locationState, calendar: calendarState)
    }

    var privacyActions: PrivacyPaneActions {
        PrivacyPaneActions(
            openMicrophoneSettings: { [commands] in commands.openPrivacySettings(for: .microphonePermission) },
            openSystemAudioSettings: { [commands] in commands.openPrivacySettings(for: .systemAudioSilent) },
            openLocationSettings: { [commands] in commands.openLocationSettings() },
            openCalendarSettings: { [commands] in commands.openCalendarSettings() },
            appeared: { [self] in refreshPermissions() })
    }

    /// The person may have changed a permission in System Settings.
    func refreshPermissions() {
        microphone = .microphone
        contextAccess.refresh()
    }

    // MARK: Licence

    var licenseState: LicensePaneState {
        let form: LicensePaneState.Form
        switch license.status {
        case .community: form = .community
        case .unlicensed: form = .unlicensed
        case .licensed(.polar(let maskedKey, let activatedAt)): form = .key(maskedKey: maskedKey, activatedAt: activatedAt)
        case .licensed(.file(let licenseID, let email)): form = .file(licenseID: licenseID, email: email)
        }
        return LicensePaneState(form: form, isBusy: licenseIsBusy, message: licenseMessage)
    }

    var licenseActions: LicensePaneActions {
        LicensePaneActions(
            activate: { [self, license] key in
                runLicenseAction {
                    try await license.activate(key: key)
                    return .activated
                }
            },
            buy: { [commands] in commands.buyLicense() },
            openLicenseFile: { [self] in importLicenseFile() },
            check: { [self, license] in
                runLicenseAction {
                    try await license.check()
                    return license.status == .unlicensed ? .revoked : .stillValid
                }
            },
            manageDevices: { [commands] in commands.manageLicenseDevices() },
            buyOfficialBuild: { if let url = Self.websiteURL { NSWorkspace.shared.open(url) } },
            appeared: { [self] in licenseMessage = nil })
    }

    /// Runs one call to Polar and shows its outcome. A second call cannot start while one is running.
    private func runLicenseAction(_ work: @escaping @MainActor () async throws -> LicensePaneState.Message) {
        guard !licenseIsBusy else { return }
        licenseIsBusy = true
        licenseMessage = nil
        Task {
            do {
                licenseMessage = try await work()
            } catch {
                licenseMessage = .failed(Self.failure(for: error))
            }
            licenseIsBusy = false
        }
    }

    private func importLicenseFile() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = UTType(filenameExtension: "lmemolicense").map { [$0] } ?? []
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try license.importFile(at: url)
            licenseMessage = .activated
        } catch {
            licenseMessage = .failed(Self.failure(for: error))
        }
    }

    private static func failure(for error: any Error) -> LicensePaneState.Failure {
        switch error {
        case LicenseError.keyNotFound: .keyNotFound
        case LicenseError.activationRefused: .activationRefused
        case LicenseError.offline, is HTTPClientError: .offline
        case LicenseError.unexpected(let status): .unexpected(status: status)
        case is LicenseFileError: .invalidFile
        // The only other failure is storing the licence in the keychain.
        default: .notSaved
        }
    }

    // MARK: About

    var aboutState: AboutPaneState {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)?.description
        let build = info?["CFBundleVersion"] as? String
        let acknowledgements = Bundle.main.url(forResource: "Acknowledgements", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return AboutPaneState(
            version: version ?? L10n.string("about.development"), build: build == version ? nil : build, acknowledgements: acknowledgements,
            canCheckForUpdates: updates.isAvailable)
    }

    var aboutActions: AboutPaneActions {
        AboutPaneActions(
            openWebsite: { if let url = Self.websiteURL { NSWorkspace.shared.open(url) } },
            openSourceCode: { if let url = Self.sourceURL { NSWorkspace.shared.open(url) } },
            checkForUpdates: { [commands] in commands.checkForUpdates() },
            showWhatsNew: { [commands] in commands.showWhatsNew() })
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
