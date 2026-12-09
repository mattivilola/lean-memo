// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import UniformTypeIdentifiers

extension CGPoint {
    /// Where the pointer is, in Core Graphics global coordinates: the display under it is the one that is captured.
    static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }
}

/// Everything a person can ask the app to do, shared by the status item, the popover and the panels.
@MainActor
final class AppCommands {
    private let coordinator: CaptureCoordinator
    private let library: Library
    private let settings: AppSettings
    private let screenshots: ScreenshotService
    private let automaticScreenshots: AutomaticScreenshots
    private let transcription: TranscriptionService
    private let notes: NotesService
    private let descriptions: DescriptionService
    private let updates: Updates
    private let presentSettings: (SettingsPane?) -> Void
    private let presentLibrary: (Int64?) -> Void
    private let presentWelcomeGuide: () -> Void

    private static let checkoutURL = URL(string: "https://buy.polar.sh/polar_cl_QVdkLgZV4fYzUScxWh6gTLrpKsJ6IWi5arRGr4TRcoH")
    private static let customerPortalURL = URL(string: "https://polar.sh/iloapplications/portal")
    private let presentWhatsNew: () -> Void

    private var store: SessionStore? { library.store }

    init(
        coordinator: CaptureCoordinator, library: Library, settings: AppSettings, screenshots: ScreenshotService,
        automaticScreenshots: AutomaticScreenshots, transcription: TranscriptionService, notes: NotesService,
        descriptions: DescriptionService, updates: Updates,
        presentSettings: @escaping (SettingsPane?) -> Void,
        presentLibrary: @escaping (Int64?) -> Void, presentWhatsNew: @escaping () -> Void,
        presentWelcomeGuide: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.library = library
        self.settings = settings
        self.screenshots = screenshots
        self.automaticScreenshots = automaticScreenshots
        self.transcription = transcription
        self.notes = notes
        self.descriptions = descriptions
        self.updates = updates
        self.presentSettings = presentSettings
        self.presentLibrary = presentLibrary
        self.presentWhatsNew = presentWhatsNew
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

    /// Opens the page that says how to install the program of a subscription.
    func openInstallPage(for kind: AIProviderKind) { open(kind.installURL) }

    func buyLicense() { open(Self.checkoutURL) }
    func manageLicenseDevices() { open(Self.customerPortalURL) }

    private func open(_ url: URL?) {
        if let url { NSWorkspace.shared.open(url) }
    }

    func showSettings(_ pane: SettingsPane? = nil) { presentSettings(pane) }
    func showAbout() { showSettings(.about) }
    func showWhatsNew() { presentWhatsNew() }
    func showWelcomeGuide() { presentWelcomeGuide() }
    var canCheckForUpdates: Bool { updates.isAvailable }
    func checkForUpdates() { updates.checkForUpdates() }

    /// Opens the Library window, with the session selected when one is given.
    func showLibrary(sessionID: Int64? = nil) { presentLibrary(sessionID) }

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
        let pointer = CGPoint.pointer
        Task { await screenshots.take(at: pointer) }
    }

    /// Asks for the Screen Recording permission when an option that takes screenshots by itself is switched on and it is missing,
    /// the way the screenshot button does.
    func allowAutomaticScreenshots() {
        if !screenshots.isPermitted { openScreenRecordingSettings() }
    }

    /// Pauses automatic screenshots for the recording that is running, or resumes them.
    func toggleAutomaticScreenshots() { automaticScreenshots.setOnHold(!automaticScreenshots.isOnHold) }

    func openLocationSettings() { openPrivacyPane("Privacy_LocationServices") }
    func openCalendarSettings() { openPrivacyPane("Privacy_Calendars") }

    func showInFinder(screenshot: Screenshot) {
        guard let store else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.storage.url(forRelativePath: screenshot.relativePath)])
    }

    /// Shows the picture of a screenshot in Finder.
    func showInFinder(screenshotID: Int64) {
        guard let screenshot = try? store?.screenshot(id: screenshotID) else { return }
        showInFinder(screenshot: screenshot)
    }

    /// Opens the picture of a screenshot in the default app.
    func open(screenshotID: Int64) {
        guard let store, let screenshot = try? store.screenshot(id: screenshotID) else { return }
        NSWorkspace.shared.open(store.storage.url(forRelativePath: screenshot.relativePath))
    }

    func deleteScreenshot(id: Int64) {
        perform("deleting a screenshot") { try store?.deleteScreenshot(id: id) }
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyConsentLine() {
        copyToPasteboard(settings.effectiveConsentLine)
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

    func transcribeAgain(sessionID: Int64) {
        transcription.transcribeAgain(sessionID: sessionID)
    }

    /// Writes the notes of a meeting through the connected AI, or writes them again.
    func writeNotes(sessionID: Int64) {
        notes.write(sessionID: sessionID)
    }

    /// Has the connected AI describe a screenshot, or describe it again.
    func describe(screenshotID: Int64) {
        descriptions.describe(screenshotID: screenshotID)
    }

    /// Keeps a meeting from the AI, or allows it again. Notes and descriptions being written for it are dropped; the ones already
    /// written stay.
    func setAIExcluded(_ isExcluded: Bool, for sessionID: Int64) {
        perform("changing whether a meeting is kept from the AI") { try store?.setAIExcluded(isExcluded, for: sessionID) }
        if isExcluded { notes.cancel(sessionID: sessionID) }
    }

    /// Asks where to save and writes the session's notes and transcript there in `format`. Nothing leaves the Mac.
    func export(sessionID: Int64, as format: SessionExport.Format) {
        guard let session = try? store?.session(id: sessionID), session.status != .recording else { return }
        let text = format.text(of: exportDocument(of: session, id: sessionID, content: .everything))
        let panel = NSSavePanel()
        switch format {
        case .markdown: panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        case .plainText: panel.allowedContentTypes = [.plainText]
        }
        panel.nameFieldStringValue = SessionExport.fileName(for: session, format: format)
        panel.canCreateDirectories = true
        let write: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                AppLog.app.error("exporting a transcript failed: \(String(describing: error), privacy: .public)")
                NSApp.presentError(error)
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: write)
        } else {
            panel.begin(completionHandler: write)
        }
    }

    /// Puts the notes, the transcript or both of a session on the pasteboard, as formatted text or as Markdown.
    func copy(sessionID: Int64, content: SessionExport.Content, style: CopyStyle) {
        guard let session = try? store?.session(id: sessionID), session.status != .recording else { return }
        let document = exportDocument(of: session, id: sessionID, content: content)
        NSPasteboard.general.clearContents()
        switch style {
        case .formatted:
            NSPasteboard.general.setString(document.html, forType: .html)
            NSPasteboard.general.setString(document.plainText, forType: .string)
        case .markdown:
            NSPasteboard.general.setString(document.markdown, forType: .string)
        }
    }

    private func exportDocument(of session: Session, id: Int64, content: SessionExport.Content) -> ExportDocument {
        let segments = (try? store?.segments(for: id)) ?? []
        return SessionExport.document(
            session: session, segments: segments, notes: (try? store?.notes(for: id))?.content, content: content,
            labels: Self.exportLabels)
    }

    private static var exportLabels: SessionExport.Labels {
        SessionExport.Labels(
            me: L10n.string("transcript.me"), others: L10n.string("transcript.others"), transcript: L10n.string("detail.tab.transcript"),
            summary: L10n.string("notes.summary"), whoAndWhere: L10n.string("notes.whoAndWhere"),
            participants: L10n.string("notes.participants"), place: L10n.string("notes.place"), companies: L10n.string("notes.companies"),
            topics: L10n.string("notes.topics"), decisions: L10n.string("notes.decisions"), actionItems: L10n.string("notes.actionItems"),
            openQuestions: L10n.string("notes.openQuestions"), ownerFormat: L10n.string("notes.owner", "%@"),
            dueFormat: L10n.string("notes.due", "%@"))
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
            dismissSpeechModelPrompt: { [transcription] in transcription.dismissModelPrompt() },
            showLibrary: { [self] in showLibrary() },
            showSession: { [self] in showLibrary(sessionID: $0) },
            checkForUpdates: { [self] in checkForUpdates() },
            toggleAutomaticScreenshots: { [self] in toggleAutomaticScreenshots() })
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
            toggleMicrophoneMute: { [self] in toggleMicrophoneMute() }, takeScreenshot: { [self] in takeScreenshot() },
            toggleAutomaticScreenshots: { [self] in toggleAutomaticScreenshots() })
    }
}
