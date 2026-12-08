// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import SwiftUI

/// A button that records a shortcut: click, press the keys, Escape cancels. The pressed key is consumed
/// until it is released, so a recorded combination cannot trigger anything while it is being set.
@MainActor
final class KeyRecorderButton: NSButton {
    var hotkey: Hotkey? { didSet { if !isRecording { title = idleTitle } } }
    var recordingTitle = ""
    var releaseTitle = ""
    /// Returns true when the combination is refused; recording then continues.
    var reject: (Hotkey) -> Bool = { _ in false }
    var onRecordingChanged: (Bool) -> Void = { _ in }
    private var releaseKey: UInt16?
    private var monitor: Any?
    private var observers: [any NSObjectProtocol] = []

    var isRecording: Bool { monitor != nil }

    private var idleTitle: String { hotkey.map(HotkeyDisplay.string(for:)) ?? "" }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        controlSize = .small
        target = self
        action = #selector(begin)
    }

    required init?(coder: NSCoder) {
        fatalError("Programmatic views only")
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    @objc private func begin() {
        guard !isRecording else { return }
        title = recordingTitle
        onRecordingChanged(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.capture(event) ?? event
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopRecording() }
            },
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopRecording() }
            },
        ]
    }

    private func capture(_ event: NSEvent) -> NSEvent? {
        if event.type == .keyUp {
            if releaseKey == event.keyCode { stopRecording() }
            return nil
        }
        if event.isARepeat || releaseKey != nil { return nil }
        if event.keyCode == 53 {
            stopRecording()
            return nil
        }
        var modifiers: Hotkey.Modifiers = []
        let flags = event.modifierFlags
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        if reject(Hotkey(keyCode: event.keyCode, modifiers: modifiers)) { return nil }
        releaseKey = event.keyCode
        title = releaseTitle
        return nil
    }

    func stopRecording() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        releaseKey = nil
        title = idleTitle
        onRecordingChanged(false)
    }
}

struct HotkeyRecorder: NSViewRepresentable {
    let hotkey: Hotkey?
    let recordingTitle: String
    let releaseTitle: String
    let reject: (Hotkey) -> Bool
    let onRecordingChanged: (Bool) -> Void

    func makeNSView(context: Context) -> KeyRecorderButton {
        KeyRecorderButton()
    }

    func updateNSView(_ button: KeyRecorderButton, context: Context) {
        button.recordingTitle = recordingTitle
        button.releaseTitle = releaseTitle
        button.reject = reject
        button.onRecordingChanged = onRecordingChanged
        button.hotkey = hotkey
    }

    static func dismantleNSView(_ button: KeyRecorderButton, coordinator: ()) {
        button.stopRecording()
    }
}
