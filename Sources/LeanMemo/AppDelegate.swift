// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCapture
import LeanMemoCore
import LeanMemoUI
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private var coordinator: CaptureCoordinator?
    private var transcription: TranscriptionService?
    private var library: Library?
    private var hotkeys: GlobalHotKeys?
    private var license: LicenseManager?
    private var settingsModel: SettingsModel?
    private var commands: AppCommands?
    private var welcomeGuide: WelcomeGuideController?
    private var settingsWindow: SettingsWindowController?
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

        let screenshots = ScreenshotService(
            store: library.store, capturer: ScreenCaptureKitCapturer(), recognizer: VisionTextRecognizer(),
            activeSession: { [unowned coordinator] in coordinator.activeSession },
            isPaused: { [unowned coordinator] in if case .paused = coordinator.phase { true } else { false } }, now: { .now },
            calendar: .current)
        self.screenshots = screenshots

        let commands = AppCommands(
            coordinator: coordinator, library: library, settings: settings, screenshots: screenshots, transcription: transcription
        ) { [weak self] in
            self?.showSettings($0)
        } presentWelcomeGuide: { [weak self] in
            self?.showWelcomeGuide()
        }
        self.commands = commands
        let hotkeys = GlobalHotKeys()
        hotkeys.onAction = { [commands] in commands.perform($0) }
        let folderChange = FolderChange(
            library: library, settings: settings, prompts: FolderAlerts(), isCaptureIdle: { [unowned coordinator] in !coordinator.phase.isCapturing },
            settle: { [unowned coordinator] in
                await coordinator.idle()
                await screenshots.idle()
            })
        let model = SettingsModel(
            settings: settings, coordinator: coordinator, library: library, commands: commands, hotkeys: hotkeys,
            openAtLogin: OpenAtLogin(item: SystemLoginItem()), folderChange: folderChange, license: license, flavor: BuildFlavor.current,
            transcription: transcription)
        let meterDriver = MeterDriver(recorder: recorder)
        let artwork = MenuBarArtwork.image(named: "idle", isTemplate: true).map {
            BrandArtwork(appIcon: Image(nsImage: NSApp.applicationIconImage), symbol: Image(nsImage: $0), menuBar: MenuBarArtwork.guideIcons)
        }
        self.library = library
        self.hotkeys = hotkeys
        settingsModel = model
        brandArtwork = artwork
        let popover = PopoverController(
            coordinator: coordinator, store: library.store, model: model, transcription: transcription, meterDriver: meterDriver,
            artwork: artwork, actions: commands.popoverActions)
        let statusItem = StatusItemController(coordinator: coordinator, commands: commands) { popover.toggle(relativeTo: $0) }
        let overlay = OverlayController(
            coordinator: coordinator, settings: settings, commands: commands, meterDriver: meterDriver,
            artwork: artwork, isStatusItemOnScreen: { [weak statusItem] in statusItem?.isOnScreen ?? false })
        statusItem.onVisibilityChange = { [weak overlay] in overlay?.update() }
        let feedback = ScreenshotFeedback(commands: commands, artwork: artwork) { [unowned overlay] in overlay.freeTop(on: $0) }
        screenshotFeedback = feedback
        screenshots.onEvent = { [weak coordinator, feedback] event in
            switch event {
            case .permissionNeeded: coordinator?.setAttention(.screenRecordingPermission, isRaised: true)
            case .saved: coordinator?.setAttention(.screenRecordingPermission, isRaised: false)
            default: break
            }
            feedback.handle(event)
        }
        popoverController = popover
        statusItemController = statusItem
        overlayController = overlay
        library.onChange = { [weak coordinator, weak popover, weak screenshots, weak transcription] store in
            coordinator?.setStore(store)
            popover?.setStore(store)
            screenshots?.setStore(store)
            transcription?.libraryChanged(store)
        }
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
        if settings.welcomeGuideSeen {
            overlay.showLaunchNotice(isEnabled: settings.isEnabled) { [weak statusItem] in statusItem?.frameOnScreen }
        } else {
            showWelcomeGuide()
        }
    }

    /// The one reaction to a change of any setting.
    private func settingsDidChange() {
        coordinator?.settingsChanged()
        overlayController?.settingsChanged()
        settingsModel?.settingsChanged()
    }

    private func showSettings(_ pane: SettingsPane?) {
        guard let settingsModel else { return }
        let controller = settingsWindow ?? SettingsWindowController(model: settingsModel, artwork: brandArtwork)
        settingsWindow = controller
        controller.show(pane)
    }

    /// Opens the welcome guide at its first step, or brings it to the front when it is open.
    private func showWelcomeGuide() {
        if let welcomeGuide {
            welcomeGuide.show()
            return
        }
        guard let settingsModel, let commands, let coordinator, let license, let screenshots else { return }
        let system = WelcomeSystemModel(
            system: SystemWelcomeSystem(screenshots: screenshots), fileVault: FileVaultReader(),
            isCaptureIdle: { [unowned coordinator] in !coordinator.phase.isCapturing })
        let model = WelcomeGuideModel(
            flow: WelcomeFlow(flavor: BuildFlavor.current, license: license.status), settingsModel: settingsModel, commands: commands,
            system: system)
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
