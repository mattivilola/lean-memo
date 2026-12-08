// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import SwiftUI

/// The changelog that `package_app.py` copies into the bundle, and the version that is running.
enum ReleaseNotes {
    static var currentVersion: AppVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
    }

    static var changelog: Changelog {
        let text = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        return Changelog(markdown: text ?? "")
    }
}

/// The What's New window: one window, brought forward again when it is already open.
@MainActor
final class WhatsNewWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow

    init(changelog: Changelog, current: AppVersion?, artwork: BrandArtwork?) {
        window = CloseableWindow(contentRect: NSRect(origin: .zero, size: WhatsNewView.size), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.title = L10n.string("whatsNew.title")
        window.contentViewController = NSHostingController(
            rootView: WhatsNewView(changelog: changelog, current: current)
                .environment(\.brandArtwork, artwork)
                .tint(BrandColor.accent))
        if !window.setFrameUsingName("LeanMemoWhatsNew") { window.center() }
        window.setFrameAutosaveName("LeanMemoWhatsNew")
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
