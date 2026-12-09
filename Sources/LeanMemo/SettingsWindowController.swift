// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoUI
import SwiftUI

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
            case .ai: AIPane(state: model.aiState, actions: model.aiActions)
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

/// Where the Settings window goes for a pane.
enum SettingsWindowFrame {
    /// The frame for a window showing a pane `paneHeight` tall, with `chromeHeight` of title bar and toolbar. The window keeps its top-left corner
    /// and its width, and takes the pane's height unless that is more than `visible` (a screen's visible frame) can hold; the pane then scrolls.
    /// It moves up or down only as far as it must to lie within `visible`. Without a screen the pane's full height is used.
    static func frame(paneHeight: CGFloat, chromeHeight: CGFloat, current: NSRect, visible: NSRect?) -> NSRect {
        let height = chromeHeight + (visible.map { min(paneHeight, max($0.height - chromeHeight, 0)) } ?? paneHeight)
        var frame = NSRect(x: current.minX, y: current.maxY - height, width: current.width, height: height)
        if let visible { frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - height) }
        return frame
    }
}

/// Shows a pane at its full height and scrolls it when the window is shorter.
final class SettingsScrollView: NSScrollView {
    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        // The panes are exactly as wide as the window, so a scroller must not take any of that width.
        scrollerStyle = .overlay
        drawsBackground = false
        borderType = .noBorder
    }

    required init?(coder: NSCoder) {
        fatalError("Programmatic views only")
    }

    /// Makes `pane` the document and scrolls to its top. Hosting views are flipped, so the top is the origin and a pane shorter than the window stays at the top.
    func show(_ pane: NSView) {
        if documentView !== pane { documentView = pane }
        contentView.scroll(to: .zero)
        reflectScrolledClipView(contentView)
    }
}

/// The one Settings window: toolbar tabs, one pane at a time, and a height that follows the pane up to the height of the screen.
@MainActor
final class SettingsWindowController: NSObject, NSToolbarDelegate, NSWindowDelegate {
    private let window: NSWindow
    private let scrollView = SettingsScrollView()
    private let model: SettingsModel
    private let artwork: BrandArtwork?
    private var hosts: [SettingsPane: NSHostingController<SettingsPaneHost>] = [:]
    private var current = SettingsPane.general
    private var sizeObservation: NSKeyValueObservation?
    private var activation: (any NSObjectProtocol)?

    init(model: SettingsModel, artwork: BrandArtwork?) {
        self.model = model
        self.artwork = artwork
        window = AppWindow(contentRect: NSRect(x: 0, y: 0, width: SettingsLayout.paneWidth, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = scrollView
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
        model.refreshPermissions()
        select(pane ?? current, animate: wasVisible)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Panes

    private func select(_ pane: SettingsPane, animate: Bool) {
        let host = hosts[pane] ?? makeHost(for: pane)
        current = pane
        window.title = pane.title()
        window.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(pane.rawValue)
        host.view.alphaValue = animate ? 0 : 1
        resize(to: host, animate: animate)
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                host.view.animator().alphaValue = 1
            }
        }
        sizeObservation = host.observe(\.preferredContentSize) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let host = self.hosts[self.current] else { return }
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
        let chromeHeight = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).height - size.height
        let frame = SettingsWindowFrame.frame(
            paneHeight: size.height, chromeHeight: chromeHeight, current: window.frame, visible: (window.screen ?? NSScreen.main)?.visibleFrame)
        host.view.frame = NSRect(origin: .zero, size: size)
        scrollView.show(host.view)
        window.setFrame(frame, display: true, animate: animate)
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
