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
    private var library: Library?
    private var hotkeys: GlobalHotKeys?
    private var settingsModel: SettingsModel?
    private var settingsWindow: SettingsWindowController?
    private var whatsNewWindow: WhatsNewWindowController?
    private var updates: Updates?
    private var brandArtwork: BrandArtwork?
    private var settingsObserver: (any NSObjectProtocol)?
    private var processMonitor: AudioProcessMonitor?
    private var statusItemController: StatusItemController?
    private var popoverController: PopoverController?
    private var overlayController: OverlayController?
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
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func compose() {
        let root = settings.storageRootPath.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? StorageLocation.defaultRoot
        let library = Library(root: root)
        library.open(at: root)
        let recorder = RecorderAdapter { [weak self] event in
            switch event {
            case .failed: self?.coordinator?.recorderFailed()
            case .systemAudioSilent(let silent): self?.coordinator?.systemAudioSilent(silent)
            }
        }
        let coordinator = CaptureCoordinator(
            store: library.store, settings: settings, recorder: recorder, scheduler: TimerScheduler(), now: { .now }, calendar: .current,
            ownBundleID: AppIdentity.bundleIdentifier, noteTitle: L10n.string("note.title"), freeSpace: Self.freeSpace)
        self.coordinator = coordinator

        let updates = Updates(isCapturing: { [unowned coordinator] in coordinator.phase.isCapturing })
        self.updates = updates
        let commands = AppCommands(
            coordinator: coordinator, library: library, settings: settings, updates: updates,
            presentSettings: { [weak self] in self?.showSettings($0) }, presentWhatsNew: { [weak self] in self?.showWhatsNew() })
        let hotkeys = GlobalHotKeys()
        hotkeys.onAction = { [commands] in commands.perform($0) }
        let folderChange = FolderChange(
            library: library, settings: settings, prompts: FolderAlerts(), isCaptureIdle: { [unowned coordinator] in !coordinator.phase.isCapturing },
            settle: { [unowned coordinator] in await coordinator.idle() })
        let model = SettingsModel(
            settings: settings, coordinator: coordinator, library: library, commands: commands, hotkeys: hotkeys,
            openAtLogin: OpenAtLogin(item: SystemLoginItem()), folderChange: folderChange, updates: updates)
        let meterDriver = MeterDriver(recorder: recorder)
        let artwork = MenuBarArtwork.image(named: "idle", isTemplate: true).map {
            BrandArtwork(appIcon: Image(nsImage: NSApp.applicationIconImage), symbol: Image(nsImage: $0))
        }
        self.library = library
        self.hotkeys = hotkeys
        settingsModel = model
        brandArtwork = artwork
        let popover = PopoverController(
            coordinator: coordinator, store: library.store, model: model, updates: updates, meterDriver: meterDriver, artwork: artwork,
            actions: commands.popoverActions)
        let statusItem = StatusItemController(coordinator: coordinator, commands: commands, updates: updates) { popover.toggle(relativeTo: $0) }
        let overlay = OverlayController(
            coordinator: coordinator, settings: settings, commands: commands, meterDriver: meterDriver,
            artwork: artwork, isStatusItemOnScreen: { [weak statusItem] in statusItem?.isOnScreen ?? false })
        statusItem.onVisibilityChange = { [weak overlay] in overlay?.update() }
        popoverController = popover
        statusItemController = statusItem
        overlayController = overlay
        library.onChange = { [weak coordinator, weak popover] store in
            coordinator?.setStore(store)
            popover?.setStore(store)
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsDidChange() }
        }

        let monitor = AudioProcessMonitor { [weak coordinator] clients in coordinator?.micClientsChanged(clients) }
        processMonitor = monitor
        coordinator.start()
        monitor.start()
        model.settingsChanged()
        scheduleRetention(coordinator)
        installTerminationSignal()
        overlay.showLaunchNotice(isEnabled: settings.isEnabled) { [weak statusItem] in statusItem?.frameOnScreen }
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

    private func showSettings(_ pane: SettingsPane?) {
        guard let settingsModel else { return }
        let controller = settingsWindow ?? SettingsWindowController(model: settingsModel, artwork: brandArtwork)
        settingsWindow = controller
        controller.show(pane)
    }

    private func showWhatsNew() {
        let controller = whatsNewWindow ?? WhatsNewWindowController(
            changelog: ReleaseNotes.changelog, current: ReleaseNotes.currentVersion, artwork: brandArtwork)
        whatsNewWindow = controller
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
