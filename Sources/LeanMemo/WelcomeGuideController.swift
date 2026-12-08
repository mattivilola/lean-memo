// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import SwiftUI

private struct WelcomeGuideHost: View {
    let model: WelcomeGuideModel
    let artwork: BrandArtwork?

    var body: some View {
        WelcomeGuideView(state: model.state, actions: model.actions)
            .environment(\.brandArtwork, artwork)
            .tint(BrandColor.accent)
    }
}

/// The welcome guide's window. While it is open the app has a Dock icon, and once it is closed for any reason the guide
/// counts as seen.
@MainActor
final class WelcomeGuideController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let settings: AppSettings
    private let onClose: () -> Void
    private var activation: (any NSObjectProtocol)?

    init(model: WelcomeGuideModel, artwork: BrandArtwork?, settings: AppSettings, onClose: @escaping () -> Void) {
        self.settings = settings
        self.onClose = onClose
        let size = WelcomeLayout.windowSize
        window = AppWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        model.close = { [weak self] in self?.window.close() }
        window.title = L10n.string("welcome.window.title")
        window.isReleasedWhenClosed = false
        window.delegate = self
        let host = NSHostingView(rootView: WelcomeGuideHost(model: model, artwork: artwork))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        window.center()
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self, model] _ in
            MainActor.assumeIsolated {
                if self?.window.isVisible == true { model.refresh() }
            }
        }
    }

    isolated deinit {
        if let activation { NotificationCenter.default.removeObserver(activation) }
    }

    func show() {
        if !window.isVisible { DockPresence.windowOpened() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settings.welcomeGuideSeen = true
        DockPresence.windowClosed()
        onClose()
    }
}
