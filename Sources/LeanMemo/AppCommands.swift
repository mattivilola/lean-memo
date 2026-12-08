// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI

/// Everything a person can ask the app to do, shared by the status item, the popover and the panels.
@MainActor
final class AppCommands {
    private let coordinator: CaptureCoordinator
    private let library: Library
    private let settings: AppSettings
    private let screenshots: ScreenshotService
    private let transcription: TranscriptionService
    private let presentSettings: (SettingsPane?) -> Void
    private let presentWelcomeGuide: () -> Void

    private static let checkoutURL = URL(string: "https://buy.polar.sh/polar_cl_QVdkLgZV4fYzUScxWh6gTLrpKsJ6IWi5arRGr4TRcoH")
    private static let customerPortalURL = URL(string: "https://polar.sh/iloapplications/portal")

    private var store: SessionStore? { library.store }

    init(
        coordinator: CaptureCoordinator, library: Library, settings: AppSettings, screenshots: ScreenshotService,
        transcription: TranscriptionService,
        presentSettings: @escaping (SettingsPane?) -> Void, presentWelcomeGuide: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.library = library
        self.settings = settings
        self.screenshots = screenshots
        self.transcription = transcription
        self.presentSettings = presentSettings
        self.presentWelcomeGuide = presentWelcomeGuide
    }

    func startNote() { coordinator.send(.startNote) }
    func stop() { coordinator.send(.stop) }
    func pause() { coordinator.send(.pause) }
    func resume() { coordinator.send(.resume) }
    func toggleMicrophoneMute() { coordinator.send(.toggleMicMute) }
    func setEnabled(_ enabled: Bool) { coordinator.send(.setEnabled(enabled)) }
    func quit() { NSApp.terminate(nil) }

    func openRecordingsFolder() {
        NSWorkspace.shared.open(library.storage.root)
    }

    func buyLicense() { open(Self.checkoutURL) }
    func manageLicenseDevices() { open(Self.customerPortalURL) }

    private func open(_ url: URL?) {
        if let url { NSWorkspace.shared.open(url) }
    }

    func showSettings(_ pane: SettingsPane? = nil) { presentSettings(pane) }
    func showAbout() { showSettings(.about) }
    func showWelcomeGuide() { presentWelcomeGuide() }

    /// A shortcut does what the matching button does, and nothing in a state where the button would not apply.
    func perform(_ action: HotkeyAction) {
        let phase = coordinator.phase
        switch (action, phase) {
        case (.toggleNote, .idle): startNote()
        case (.toggleNote, .recording), (.toggleNote, .paused): stop()
        case (.pause, .recording): pause()
        case (.pause, .paused): resume()
        case (.muteMic, .recording): toggleMicrophoneMute()
        case (.screenshot, _): takeScreenshot()
        default: return
        }
        AppLog.app.info("shortcut \(action.rawValue, privacy: .public)")
    }

    func openPrivacySettings(for item: AttentionItem) {
        switch item {
        case .systemAudioSilent: openPrivacyPane("Privacy_AudioCapture")
        case .screenRecordingPermission: openScreenRecordingSettings()
        default: openPrivacyPane("Privacy_Microphone")
        }
    }

    /// Asks macOS for the permission, which it does only the first time, and opens the pane where it can be given.
    func openScreenRecordingSettings() {
        screenshots.requestPermission()
        openPrivacyPane("Privacy_ScreenCapture")
    }

    func openFileVaultSettings() { openPrivacyPane("FileVault") }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Takes a picture of the display under the pointer.
    func takeScreenshot() {
        guard coordinator.recordingAllowed else { return }
        let pointer = CGEvent(source: nil)?.location ?? .zero
        Task { await screenshots.take(at: pointer) }
    }

    func showInFinder(screenshot: Screenshot) {
        guard let store else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.storage.url(forRelativePath: screenshot.relativePath)])
    }

    func deleteScreenshot(id: Int64) {
        perform("deleting a screenshot") { try store?.deleteScreenshot(id: id) }
    }

    func copyConsentLine() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(settings.effectiveConsentLine, forType: .string)
        guard let id = coordinator.activeSession?.id else { return }
        perform("saving the consent line state") { try store?.setConsentLineCopied(id: id) }
    }

    func showInFinder(sessionID: Int64) {
        guard let session = try? store?.session(id: sessionID), let store else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.storage.url(forRelativePath: session.folderPath)])
    }

    func rename(sessionID: Int64, to title: String) {
        perform("renaming a session") { try store?.renameSession(id: sessionID, title: title) }
    }

    func delete(sessionID: Int64) {
        guard sessionID != coordinator.activeSession?.id else { return }
        perform("deleting a session") { try store?.deleteSession(id: sessionID) }
    }

    private func perform(_ description: String, _ work: () throws -> Void) {
        do {
            try work()
        } catch {
            AppLog.app.error("\(description, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Actions for the views

    var popoverActions: PopoverActions {
        PopoverActions(
            startNote: { [self] in startNote() },
            recordLiveCall: { [coordinator] in coordinator.send(.recordLiveMeeting) },
            stop: { [self] in stop() },
            pause: { [self] in pause() },
            resume: { [self] in resume() },
            toggleMicrophoneMute: { [self] in toggleMicrophoneMute() },
            turnOn: { [self] in setEnabled(true) },
            turnOff: { [self] in setEnabled(false) },
            quit: { [self] in quit() },
            openRecordingsFolder: { [self] in openRecordingsFolder() },
            openPrivacySettings: { [self] in openPrivacySettings(for: $0) },
            showSettings: { [self] in showSettings() },
            showFolderSetting: { [self] in showSettings(.recording) },
            showStorageSetting: { [self] in showSettings(.storage) },
            dismiss: { [coordinator] in coordinator.dismiss($0) },
            showInFinder: { [self] in showInFinder(sessionID: $0) },
            rename: { [self] in rename(sessionID: $0, to: $1) },
            delete: { [self] in delete(sessionID: $0) },
            buyLicense: { [self] in buyLicense() },
            showLicenseSettings: { [self] in showSettings(.license) },
            takeScreenshot: { [self] in takeScreenshot() },
            retryTranscript: { [transcription] in transcription.retry(sessionID: $0) },
            showTranscriptionSettings: { [self] in showSettings(.transcription) },
            dismissSpeechModelPrompt: { [transcription] in transcription.dismissModelPrompt() })
    }

    var bannerActions: BannerActions {
        BannerActions(
            skip: { [coordinator] in coordinator.send(.skip) },
            recordNow: { [self] in startNote() },
            neverRecord: { [coordinator] in coordinator.send(.neverRecordApp) },
            copyConsentLine: { [self] in copyConsentLine() },
            close: { [coordinator] in coordinator.bannerDismissed() })
    }

    var indicatorActions: RecordingIndicatorActions {
        RecordingIndicatorActions(
            stop: { [self] in stop() }, pause: { [self] in pause() }, resume: { [self] in resume() },
            toggleMicrophoneMute: { [self] in toggleMicrophoneMute() })
    }
}
