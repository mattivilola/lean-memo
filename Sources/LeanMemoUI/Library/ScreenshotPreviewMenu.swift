// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import Quartz

/// Quick Look can lose its image menu when it swaps previews. Keep the action on the panel
/// for the lifetime of this meeting's preview, without taking over SwiftUI's panel delegate.
@MainActor
final class ScreenshotPreviewMenu: NSObject {
    private let urls: Set<URL>
    private let title: String
    private let pasteboard: NSPasteboard
    private var monitor: Any?

    init(urls: [URL], title: String, pasteboard: NSPasteboard = .general) {
        self.urls = Set(urls)
        self.title = title
        self.pasteboard = pasteboard
        super.init()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, self.showMenu(for: event) else { return event }
            return nil
        }
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    private func showMenu(for event: NSEvent) -> Bool {
        guard event.type == .rightMouseDown || event.modifierFlags.contains(.control),
            let panel = event.window as? QLPreviewPanel, panel.contentLayoutRect.contains(event.locationInWindow),
            let view = panel.contentView, let item = copyItem(for: panel.currentPreviewItem?.previewItemURL)
        else { return false }

        // Keep any context actions the clicked view supplies, without modifying a shared menu.
        let point = view.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        let nativeMenu = view.hitTest(point)?.menu(for: event)
        if nativeMenu?.item(withTitle: title) != nil { return false }
        let menu = nativeMenu?.copy() as? NSMenu ?? NSMenu()
        if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        menu.insertItem(item, at: 0)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        return true
    }

    /// Capture the file under the pointer when the menu opens, even if the original card is still selected.
    func copyItem(for url: URL?) -> NSMenuItem? {
        guard let url, urls.contains(url) else { return nil }
        let item = NSMenuItem(title: title, action: #selector(copyImage), keyEquivalent: "")
        item.target = self
        item.representedObject = url
        return item
    }

    @objc private func copyImage(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL, let image = NSImage(contentsOf: url), image.isValid else {
            NSSound.beep()
            return
        }
        pasteboard.clearContents()
        if !pasteboard.writeObjects([image]) { NSSound.beep() }
    }
}
