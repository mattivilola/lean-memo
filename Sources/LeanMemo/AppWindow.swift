// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit

/// A window of this menu-bar app. Close has its shortcut here, so it works whether or not the app's menu bar is showing.
final class AppWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The app has no Dock icon until a window of its own is open. Each window reports when it opens and closes.
@MainActor
enum DockPresence {
    private static var openWindows = 0

    static func windowOpened() {
        openWindows += 1
        if openWindows == 1 { NSApp.setActivationPolicy(.regular) }
    }

    static func windowClosed() {
        openWindows = max(openWindows - 1, 0)
        if openWindows == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}
