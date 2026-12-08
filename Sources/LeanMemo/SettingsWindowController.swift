// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoUI
import SwiftUI

private final class SettingsWindow: NSWindow {
    /// The app has no menu bar, so Close needs its shortcut here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct SettingsPaneHost: View {
    let pane: SettingsPane
    let model: SettingsModel
    let artwork: BrandArtwork?

    var body: some View {
        Group {
            switch pane {
            case .general: GeneralPane(state: model.generalState, actions: model.generalActions)
            case .meetings: MeetingsPane(state: model.meetingsState, actions: model.meetingsActions)
            case .recording: RecordingPane(state: model.recordingState, actions: model.recordingActions)
            case .transcription: TranscriptionPane(state: model.transcriptionState, actions: model.transcriptionActions)
            case .storage: StoragePane(state: model.storageState, actions: model.storageActions)
            case .shortcuts: ShortcutsPane(state: model.shortcutsState, actions: model.shortcutsActions)
            case .privacy: PrivacyPane(state: model.privacyState, actions: model.privacyActions)
            case .license: LicensePane(state: model.licenseState, actions: model.licenseActions)
            case .about: AboutPane(state: model.aboutState, actions: model.aboutActions)
            }
        }
        .environment(\.brandArtwork, artwork)
        .tint(BrandColor.accent)
    }
}

/// The one Settings window: toolbar tabs, one pane at a time, and a height that follows the pane.
@MainActor
final class SettingsWindowController: NSObject, NSToolbarDelegate, NSWindowDelegate {
    private let window: NSWindow
    private let container = NSView()
    private let model: SettingsModel
    private let artwork: BrandArtwork?
    private var hosts: [SettingsPane: NSHostingController<SettingsPaneHost>] = [:]
    private var current = SettingsPane.general
    private var sizeObservation: NSKeyValueObservation?
    private var activation: (any NSObjectProtocol)?

    init(model: SettingsModel, artwork: BrandArtwork?) {
        self.model = model
        self.artwork = artwork
        window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: SettingsLayout.paneWidth, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = container
        let toolbar = NSToolbar(identifier: "LeanMemoSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .preference
        if !window.setFrameUsingName("LeanMemoSettings") { window.center() }
        window.setFrameAutosaveName("LeanMemoSettings")
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.window.isVisible == true else { return }
                self?.model.refreshLoginItem()
                self?.model.refreshPermissions()
            }
        }
    }

    isolated deinit {
        if let activation { NotificationCenter.default.removeObserver(activation) }
    }

    /// Shows the window, on `pane` when given and otherwise on the pane it last showed.
    func show(_ pane: SettingsPane? = nil) {
        let wasVisible = window.isVisible
        select(pane ?? current, animate: wasVisible)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Panes

    private func select(_ pane: SettingsPane, animate: Bool) {
        let host = hosts[pane] ?? makeHost(for: pane)
        if let old = hosts[current], old !== host { old.view.removeFromSuperview() }
        current = pane
        window.title = pane.title()
        window.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(pane.rawValue)
        host.view.autoresizingMask = [.width, .minYMargin]
        host.view.alphaValue = animate ? 0 : 1
        if host.view.superview == nil { container.addSubview(host.view) }
        resize(to: host, animate: animate)
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                host.view.animator().alphaValue = 1
            }
        }
        sizeObservation = host.observe(\.preferredContentSize) { [weak self, weak host] _, _ in
            MainActor.assumeIsolated {
                guard let self, let host, self.hosts[self.current] === host else { return }
                self.resize(to: host, animate: self.window.isVisible)
            }
        }
    }

    private func makeHost(for pane: SettingsPane) -> NSHostingController<SettingsPaneHost> {
        let host = NSHostingController(rootView: SettingsPaneHost(pane: pane, model: model, artwork: artwork))
        host.sizingOptions = .preferredContentSize
        hosts[pane] = host
        return host
    }

    private func resize(to host: NSHostingController<SettingsPaneHost>, animate: Bool) {
        let size = host.sizeThatFits(in: CGSize(width: SettingsLayout.paneWidth, height: .greatestFiniteMagnitude))
        let content = NSRect(origin: .zero, size: size)
        var frame = window.frameRect(forContentRect: content)
        frame.origin = window.frame.origin
        frame.origin.y += window.frame.height - frame.height
        host.view.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        window.setFrame(frame, display: true, animate: animate)
        host.view.frame = NSRect(x: 0, y: container.bounds.height - size.height, width: container.bounds.width, height: size.height)
    }

    // MARK: Toolbar

    nonisolated func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPane.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }

    nonisolated func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    nonisolated func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    nonisolated func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        MainActor.assumeIsolated {
            guard let pane = SettingsPane(rawValue: identifier.rawValue) else { return nil }
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = pane.title()
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title())
            item.target = self
            item.action = #selector(paneSelected(_:))
            return item
        }
    }

    @objc private func paneSelected(_ sender: NSToolbarItem) {
        guard let pane = SettingsPane(rawValue: sender.itemIdentifier.rawValue), pane != current else { return }
        select(pane, animate: true)
    }
}
