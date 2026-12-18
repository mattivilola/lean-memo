// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import QuartzCore

/// The menu-bar item: the indicator for the capture state, the popover on click and a menu on right click.
@MainActor
final class StatusItemController: NSObject {
    private static let pulseKey = "pulse"

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let coordinator: CaptureCoordinator
    private let commands: AppCommands
    private let updates: Updates
    private let togglePopover: (NSStatusBarButton) -> Void
    private var frameTimer: Timer?
    private var appearanceObservation: NSKeyValueObservation?
    private var observers: [any NSObjectProtocol] = []
    private var lastIsOnScreen: Bool?

    /// Called when the item may have appeared on or disappeared from the screen.
    var onVisibilityChange: () -> Void = {}

    init(coordinator: CaptureCoordinator, commands: AppCommands, updates: Updates, togglePopover: @escaping (NSStatusBarButton) -> Void) {
        self.coordinator = coordinator
        self.commands = commands
        self.updates = updates
        self.togglePopover = togglePopover
        super.init()
        guard let button = statusItem.button else { return }
        button.wantsLayer = true
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel(AppIdentity.displayName)
        appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.render() }
        }
        observeSystem()
        observeChanges(of: { [coordinator, updates] in (coordinator.indicator, coordinator.phase, updates.availableVersion) }, apply: { [weak self] _ in self?.render() })
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        frameTimer?.invalidate()
    }

    /// The item's frame in screen coordinates.
    var frameOnScreen: NSRect? { statusItem.button?.window?.frame }

    /// True while the item is shown in a menu bar; false when it is removed or hidden, for example behind the notch.
    var isOnScreen: Bool {
        guard statusItem.isVisible, let window = statusItem.button?.window else { return false }
        return window.occlusionState.contains(.visible) && NSScreen.screens.contains { $0.frame.intersects(window.frame) }
    }

    // MARK: Rendering

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private var isDark: Bool {
        statusItem.button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func render() {
        guard let button = statusItem.button else { return }
        frameTimer?.invalidate()
        frameTimer = nil
        button.layer?.removeAnimation(forKey: Self.pulseKey)
        let state = coordinator.indicator
        let isUnlicensed = !coordinator.recordingAllowed && coordinator.phase == .idle
        var description = isUnlicensed ? L10n.string("statusItem.unlicensed") : Self.description(of: state)
        if let version = updates.availableVersion { description += ". " + L10n.string("updates.available", version) }
        button.setAccessibilityValue(description)
        button.toolTip = "\(AppIdentity.displayName): \(description)"
        let visible = isOnScreen
        lastIsOnScreen = visible
        let shouldAnimate = !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled && visible
        let suffix = isDark ? "-on-dark" : ""
        switch state {
        case .idle: button.image = MenuBarArtwork.image(named: "idle", isTemplate: true)
        case .disabled: button.image = MenuBarArtwork.image(named: "disabled", isTemplate: true)
        case .attention: button.image = MenuBarArtwork.image(named: "attention", isTemplate: true)
        case .paused: button.image = MenuBarArtwork.image(named: "paused\(suffix)", isTemplate: false)
        case .muted: button.image = MenuBarArtwork.image(named: "muted\(suffix)", isTemplate: false)
        case .recording:
            button.image = MenuBarArtwork.image(named: "recording\(suffix)", isTemplate: false)
            if shouldAnimate { startPulse(on: button) }
        case .detected:
            renderDetected(on: button, animate: shouldAnimate)
        case .processing:
            renderProcessing(on: button, animate: shouldAnimate)
        }
    }

    private func startPulse(on button: NSStatusBarButton) {
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1.0
        pulse.toValue = 0.4
        pulse.duration = 0.8
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        button.layer?.add(pulse, forKey: Self.pulseKey)
    }

    private func renderDetected(on button: NSStatusBarButton, animate: Bool) {
        guard animate, case .countdown(_, let deadline) = coordinator.phase else {
            button.image = MenuBarArtwork.image(named: "detected", isTemplate: true)
            return
        }
        let update = { [weak button] in
            let remaining = deadline.timeIntervalSinceNow / CaptureStateMachine.countdown
            button?.image = MenuBarArtwork.detected(remaining: remaining)
        }
        update()
        startFrameTimer(interval: 1.0 / 20) { update() }
    }

    private func renderProcessing(on button: NSStatusBarButton, animate: Bool) {
        guard animate else {
            button.image = MenuBarArtwork.image(named: "processing", isTemplate: true)
            return
        }
        var index = 0
        let update = { [weak button] in
            button?.image = MenuBarArtwork.processingFrame(index)
            index += 1
        }
        update()
        startFrameTimer(interval: 1.0 / 8) { update() }
    }

    private func startFrameTimer(interval: TimeInterval, _ tick: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private static func description(of state: IndicatorState) -> String {
        switch state {
        case .idle: L10n.string("statusItem.idle")
        case .detected: L10n.string("statusItem.detected")
        case .recording: L10n.string("statusItem.recording")
        case .muted: L10n.string("statusItem.muted")
        case .paused: L10n.string("statusItem.paused")
        case .processing: L10n.string("statusItem.processing")
        case .attention: L10n.string("statusItem.attention")
        case .disabled: L10n.string("statusItem.disabled")
        }
    }

    // MARK: System changes

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        })
        let notifications: [(Notification.Name, AnyObject?)] = [
            (NSWindow.didChangeOcclusionStateNotification, statusItem.button?.window),
            (NSWindow.didChangeScreenNotification, statusItem.button?.window),
            (NSApplication.didChangeScreenParametersNotification, nil),
        ]
        for (name, object) in notifications {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.onVisibilityChange()
                    if self.isOnScreen != self.lastIsOnScreen { self.render() }
                }
            })
        }
    }

    // MARK: Clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusItem.menu = makeMenu()
            sender.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePopover(sender)
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let phase = coordinator.phase
        var isActive = false
        var isRecording = false
        var isPaused = false
        switch phase {
        case .recording: (isActive, isRecording) = (true, true)
        case .paused: (isActive, isPaused) = (true, true)
        default: break
        }
        let isDisabled = phase == .disabled
        var isMuted = false
        if case .recording(let capture) = phase { isMuted = capture.isMicMuted }

        add(isActive ? L10n.string("action.stop") : L10n.string("menu.startNote"), enabled: !isDisabled && (isActive || coordinator.recordingAllowed), to: menu) { [commands] in
            isActive ? commands.stop() : commands.startNote()
        }
        add(isPaused ? L10n.string("action.resume") : L10n.string("action.pause"), enabled: isActive, to: menu) { [commands] in
            isPaused ? commands.resume() : commands.pause()
        }
        add(isMuted ? L10n.string("menu.unmute") : L10n.string("menu.mute"), enabled: isRecording, to: menu) { [commands] in
            commands.toggleMicrophoneMute()
        }
        menu.addItem(.separator())
        add(L10n.string("library.open"), enabled: true, to: menu, keyEquivalent: "l") { [commands] in commands.showLibrary() }
        add(L10n.string("footer.openFolder"), enabled: true, to: menu) { [commands] in commands.openRecordingsFolder() }
        add(L10n.string("menu.settings"), enabled: true, to: menu, keyEquivalent: ",") { [commands] in commands.showSettings() }
        add(L10n.string("menu.about"), enabled: true, to: menu) { [commands] in commands.showAbout() }
        add(L10n.string("menu.checkForUpdates"), enabled: updates.isAvailable, to: menu) { [commands] in commands.checkForUpdates() }
        menu.addItem(.separator())
        add(L10n.string("footer.quit"), enabled: true, to: menu) { [commands] in commands.quit() }
        return menu
    }

    private func add(_ title: String, enabled: Bool, to menu: NSMenu, keyEquivalent: String = "", handler: @escaping @MainActor () -> Void) {
        let item = ClosureMenuItem(title: title, keyEquivalent: keyEquivalent, handler: handler)
        item.isEnabled = enabled
        menu.addItem(item)
    }
}

@MainActor
private final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, keyEquivalent: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("Programmatic menu items only")
    }

    @objc private func run() {
        handler()
    }
}
