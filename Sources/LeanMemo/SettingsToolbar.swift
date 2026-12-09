// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoUI

/// The tabs of the Settings window: one toolbar item for each pane, in the window's titlebar.
@MainActor
final class SettingsToolbar: NSObject, NSToolbarDelegate {
    let toolbar = NSToolbar(identifier: "LeanMemoSettings")
    /// Called with the pane whose tab was clicked.
    var onSelect: @MainActor (SettingsPane) -> Void = { _ in }
    private let locale: Locale

    init(locale: Locale = .current) {
        self.locale = locale
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
    }

    /// Puts the tabs in `window`, in the style of a Settings window.
    func install(in window: NSWindow) {
        window.toolbar = toolbar
        window.toolbarStyle = .preference
    }

    /// Marks the tab of the pane that is open.
    func select(_ pane: SettingsPane) {
        toolbar.selectedItemIdentifier = Self.identifier(of: pane)
    }

    private static func identifier(of pane: SettingsPane) -> NSToolbarItem.Identifier {
        NSToolbarItem.Identifier(pane.rawValue)
    }

    // MARK: NSToolbarDelegate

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
            let title = pane.title(locale: locale)
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: title)
            item.target = self
            item.action = #selector(tabClicked(_:))
            return item
        }
    }

    @objc private func tabClicked(_ sender: NSToolbarItem) {
        if let pane = SettingsPane(rawValue: sender.itemIdentifier.rawValue) { onSelect(pane) }
    }
}
