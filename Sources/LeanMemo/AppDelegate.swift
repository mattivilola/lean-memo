// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoAI
import LeanMemoCapture
import LeanMemoCore
import LeanMemoUI
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private var coordinator: CaptureCoordinator?
    private var transcription: TranscriptionService?
    private var notes: NotesService?
    private var descriptions: DescriptionService?
    private var library: Library?
    private var hotkeys: GlobalHotKeys?
    private var license: LicenseManager?
    private var settingsModel: SettingsModel?
    private var commands: AppCommands?
    private var welcomeGuide: WelcomeGuideController?
    private var settingsWindow: SettingsWindowController?
    private var libraryWindow: LibraryWindowController?
    private var whatsNewWindow: WhatsNewWindowController?
    private var updates: Updates?
    private var brandArtwork: BrandArtwork?
    private var settingsObserver: (any NSObjectProtocol)?
    private var processMonitor: AudioProcessMonitor?
    private var statusItemController: StatusItemController?
    private var popoverController: PopoverController?
    private var overlayController: OverlayController?
    private var screenshots: ScreenshotService?
    private var screenshotFeedback: ScreenshotFeedback?
    private var terminationSignal: DispatchSourceSignal?
    private var retentionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleIdentifier)
            .filter { $0 != NSRunningApplication.current }
        guard others.isEmpty else {
            NSApp.terminate(nil)
            return
        }
        compose()
    }

    /// A normal quit finishes the recording in progress, so a file is never left unfinalised.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        welcomeGuide?.appWillTerminate()
        guard let coordinator else { return .terminateNow }
        coordinator.send(.stop)
        Task {
            await coordinator.idle()
            await transcription?.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func compose() {
        let root = settings.storageRootPath.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? StorageLocation.defaultRoot
        let library = Library(root: root)
        library.open(at: root)
        let license = LicenseManager(
            flavor: BuildFlavor.current, store: KeychainLicenseStore(), client: PolarLicenseClient(http: AllowListedHTTPClient()))
        self.license = license
        let recorder = RecorderAdapter { [weak self] event in
            switch event {
            case .failed: self?.coordinator?.recorderFailed()
            case .systemAudioSilent(let silent): self?.coordinator?.systemAudioSilent(silent)
            }
        }
        let coordinator = CaptureCoordinator(
            store: library.store, settings: settings, recorder: recorder, scheduler: TimerScheduler(), now: { .now }, calendar: .current,
            ownBundleID: AppIdentity.bundleIdentifier, noteTitle: L10n.string("note.title"), freeSpace: Self.freeSpace,
            recordingAllowed: license.status.allowsRecording)
        self.coordinator = coordinator
        observeChanges(of: { license.status.allowsRecording }, apply: { [weak coordinator] in coordinator?.setRecordingAllowed($0) })
        let modelStore = SpeechModelStore(directory: SpeechModelCatalog.installDirectory(override: settings.modelsPath))
        let transcription = TranscriptionService(
            settings: settings, installer: SpeechModelInstaller(store: modelStore), modelStore: modelStore, coordinator: coordinator,
            workerURL: Bundle.main.url(forAuxiliaryExecutable: "LeanMemoWorker"))
        self.transcription = transcription
        let ai = AIConnection(settings: settings, keys: KeychainAIKeyStore(), http: AllowListedHTTPClient())
        let aiQueue = AIQueue()
        let descriptions = DescriptionService(settings: settings, ai: { [unowned ai] in ai.connectedAI }, queue: aiQueue)
        descriptions.setStore(library.store)
        self.descriptions = descriptions
        let notes = NotesService(settings: settings, ai: { [unowned ai] in ai.connectedAI }, queue: aiQueue, descriptions: descriptions)
        notes.setStore(library.store)
        self.notes = notes

        let capturer = ScreenCaptureKitCapturer()
        let screenshots = ScreenshotService(
            store: library.store, capturer: capturer, recognizer: VisionTextRecognizer(),
            activeSession: { [unowned coordinator] in coordinator.activeSession },
            isPaused: { [unowned coordinator] in if case .paused = coordinator.phase { true } else { false } }, now: { .now },
            calendar: .current)
        self.screenshots = screenshots
        let automaticScreenshots = AutomaticScreenshots(
            settings: settings, screenshots: screenshots, capturer: capturer, pointer: { .pointer }, now: { .now },
            setPermissionMissing: { [weak coordinator] in coordinator?.setAttention(.screenRecordingPermission, isRaised: $0) })
        let location = SystemLocation()
        let calendar = SystemCalendar()
        let sessionContext = SessionContext(store: library.store, settings: settings, location: location, calendar: calendar, now: { .now })
        coordinator.onRecordingChange = { [automaticScreenshots, sessionContext] change in
            switch change {
            case .started(let session):
                automaticScreenshots.recordingStarted(session)
                sessionContext.begin(for: session)
            case .paused: automaticScreenshots.recordingPaused()
            case .resumed: automaticScreenshots.recordingResumed()
            case .ended: automaticScreenshots.recordingEnded()
            }
        }

        let updates = Updates(isCapturing: { [unowned coordinator] in coordinator.phase.isCapturing })
        self.updates = updates
        let commands = AppCommands(
            coordinator: coordinator, library: library, settings: settings, screenshots: screenshots, automaticScreenshots: automaticScreenshots,
            transcription: transcription, notes: notes,
            descriptions: descriptions, updates: updates, presentSettings: { [weak self] in self?.showSettings($0) },
            presentLibrary: { [weak self] in self?.showLibrary($0) }, presentWhatsNew: { [weak self] in self?.showWhatsNew() },
            presentWelcomeGuide: { [weak self] in self?.showWelcomeGuide() })
        self.commands = commands
        let hotkeys = GlobalHotKeys()
        hotkeys.onAction = { [commands] in commands.perform($0) }
        let folderChange = FolderChange(
            library: library, settings: settings, prompts: FolderAlerts(), isCaptureIdle: { [unowned coordinator] in !coordinator.phase.isCapturing },
            settle: { [unowned coordinator] in
                await coordinator.idle()
                await screenshots.idle()
                await sessionContext.idle()
            })
        let model = SettingsModel(
            settings: settings, coordinator: coordinator, library: library, commands: commands, hotkeys: hotkeys,
            openAtLogin: OpenAtLogin(item: SystemLoginItem()), folderChange: folderChange, license: license, flavor: BuildFlavor.current,
            transcription: transcription, updates: updates, ai: ai,
            contextAccess: ContextAccess(settings: settings, location: location, calendar: calendar))
        let meterDriver = MeterDriver(recorder: recorder)
        observeChanges(of: { [coordinator] in
            if case .paused = coordinator.phase { true } else { false }
        }, apply: { [meterDriver] in meterDriver.setPaused($0) })
        let artwork = MenuBarArtwork.image(named: "idle", isTemplate: true).map {
            BrandArtwork(appIcon: Image(nsImage: NSApp.applicationIconImage), symbol: Image(nsImage: $0), menuBar: MenuBarArtwork.guideIcons)
        }
        self.library = library
        self.hotkeys = hotkeys
        settingsModel = model
        brandArtwork = artwork
        let popover = PopoverController(
            coordinator: coordinator, store: library.store, model: model, automaticScreenshots: automaticScreenshots, transcription: transcription,
            updates: updates, meterDriver: meterDriver, artwork: artwork, actions: commands.popoverActions)
        let statusItem = StatusItemController(coordinator: coordinator, commands: commands, updates: updates) { popover.toggle(relativeTo: $0) }
        let overlay = OverlayController(
            coordinator: coordinator, settings: settings, model: model, automaticScreenshots: automaticScreenshots, commands: commands,
            meterDriver: meterDriver, artwork: artwork, isStatusItemOnScreen: { [weak statusItem] in statusItem?.isOnScreen ?? false })
        statusItem.onVisibilityChange = { [weak overlay] in overlay?.update() }
        let feedback = ScreenshotFeedback(commands: commands, artwork: artwork) { [unowned overlay] in overlay.freeTop(on: $0) }
        screenshotFeedback = feedback
        screenshots.onTextRead = { [weak descriptions] id in descriptions?.screenshotRecognised(id: id) }
        screenshots.onEvent = { [weak coordinator, automaticScreenshots, feedback] event in
            switch event {
            case .permissionNeeded: coordinator?.setAttention(.screenRecordingPermission, isRaised: true)
            case .saved(let screenshot, _, _):
                coordinator?.setAttention(.screenRecordingPermission, isRaised: false)
                automaticScreenshots.screenshotTaken(screenshot)
            default: break
            }
            feedback.handle(event)
        }
        popoverController = popover
        statusItemController = statusItem
        overlayController = overlay
        let libraryWindow = LibraryWindowController(
            model: LibraryModel(store: library.store, commands: commands, ai: { [unowned ai] in ai.connectedAI }), commands: commands,
            artwork: artwork)
        self.libraryWindow = libraryWindow
        observeChanges(
            of: { [ai] in ai.isConnected },
            apply: { [weak libraryWindow, weak notes] isConnected in
                libraryWindow?.setAIConnected(isConnected)
                // Without a connection nothing may be written: the notes and descriptions under way and those that wait are dropped.
                if !isConnected { notes?.cancelAll() }
            })
        observeChanges(of: { [notes] in notes.activity }, apply: { [weak libraryWindow] in libraryWindow?.setNotesActivity($0) })
        observeChanges(of: { [descriptions] in descriptions.activity }, apply: { [weak libraryWindow] in libraryWindow?.setDescriptionActivity($0) })
        observeChanges(
            of: { [transcription] in transcription.state.running?.fraction },
            apply: { [weak libraryWindow] in libraryWindow?.setTranscriptionProgress($0) })
        library.onChange = { [
            weak coordinator, weak popover, weak screenshots, weak sessionContext, weak transcription, weak libraryWindow, weak notes,
            weak descriptions
        ] store in
            coordinator?.setStore(store)
            popover?.setStore(store)
            screenshots?.setStore(store)
            sessionContext?.setStore(store)
            transcription?.libraryChanged(store)
            libraryWindow?.setStore(store)
            notes?.setStore(store)
            descriptions?.setStore(store)
        }
        observeChanges(of: { [coordinator] in coordinator.phase.isCapturing }, apply: { [weak libraryWindow] in libraryWindow?.setCapturing($0) })
        settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsDidChange() }
        }

        let monitor = AudioProcessMonitor { [weak coordinator] clients in coordinator?.micClientsChanged(clients) }
        processMonitor = monitor
        coordinator.start()
        screenshots.start()
        transcription.start(store: library.store)
        monitor.start()
        model.settingsChanged()
        scheduleRetention(coordinator)
        installTerminationSignal()
        if settings.welcomeGuideSeen && settings.welcomeGuideStep == nil {
            overlay.showLaunchNotice(isEnabled: settings.isEnabled) { [weak statusItem] in statusItem?.frameOnScreen }
        } else {
            showWelcomeGuide()
        }
        observeChanges(of: { [coordinator] in coordinator.phase.isCapturing }, apply: { [updates] in updates.captureDidChange(isCapturing: $0) })
        announceNewVersion()
        // Sparkle starts after launch has finished, so it never delays the menu-bar icon.
        Task { updates.start() }
    }

    /// Shows What's New once after the app's version went up, and never on the very first launch.
    private func announceNewVersion() {
        guard let version = ReleaseNotes.currentVersion, settings.recordLaunch(of: version),
              ReleaseNotes.changelog.release(for: version) != nil else { return }
        showWhatsNew()
    }

    /// The one reaction to a change of any setting.
    private func settingsDidChange() {
        coordinator?.settingsChanged()
        overlayController?.settingsChanged()
        settingsModel?.settingsChanged()
    }

    private func showLibrary(_ sessionID: Int64?) {
        popoverController?.close()
        libraryWindow?.show(sessionID: sessionID)
    }

    private func showSettings(_ pane: SettingsPane?) {
        guard let settingsModel else { return }
        popoverController?.close()
        let controller = settingsWindow ?? SettingsWindowController(model: settingsModel, artwork: brandArtwork)
        settingsWindow = controller
        controller.show(pane)
    }

    private func showWhatsNew() {
        popoverController?.close()
        let controller = whatsNewWindow ?? WhatsNewWindowController(
            changelog: ReleaseNotes.changelog, current: ReleaseNotes.currentVersion, artwork: brandArtwork)
        whatsNewWindow = controller
        controller.show()
    }

    /// Opens the welcome guide on the step it was on when the app last quit, or at its first step, or brings it to the front
    /// when it is open.
    private func showWelcomeGuide() {
        popoverController?.close()
        if let welcomeGuide {
            welcomeGuide.show()
            return
        }
        guard let settingsModel, let commands, let coordinator, let license, let screenshots else { return }
        let system = WelcomeSystemModel(
            system: SystemWelcomeSystem(screenshots: screenshots), fileVault: FileVaultReader(),
            isCaptureIdle: { [unowned coordinator] in !coordinator.phase.isCapturing })
        let model = WelcomeGuideModel(
            flow: WelcomeFlow(
                flavor: BuildFlavor.current, license: license.status, resumingAt: settings.welcomeGuideStep.flatMap(WelcomeStep.init(rawValue:))),
            settings: settings, settingsModel: settingsModel, commands: commands, system: system)
        let controller = WelcomeGuideController(model: model, artwork: brandArtwork, settings: settings) { [weak self] in
            self?.welcomeGuide = nil
        }
        welcomeGuide = controller
        controller.show()
    }

    private static func freeSpace(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
    }

    private func scheduleRetention(_ coordinator: CaptureCoordinator) {
        let timer = Timer(timeInterval: 86_400, repeats: true) { [weak coordinator] _ in
            MainActor.assumeIsolated { coordinator?.runRetention() }
        }
        timer.tolerance = 3_600
        RunLoop.main.add(timer, forMode: .common)
        retentionTimer = timer
    }

    /// SIGTERM goes through the normal quit path, so the recording in progress is finalised.
    /// The quit runs from a run-loop block: a quit started inside the main dispatch queue would block the queue the stop needs.
    private func installTerminationSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        source.resume()
        terminationSignal = source
    }
}
