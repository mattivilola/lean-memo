// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import SwiftUI

private struct LibraryHost: View {
    let model: LibraryModel
    let artwork: BrandArtwork?

    var body: some View {
        LibraryView(state: model.state, actions: model.actions, playback: model.playback)
            .environment(\.brandArtwork, artwork)
            .frame(minWidth: LibraryView.minimumSize.width, minHeight: LibraryView.minimumSize.height)
    }
}

/// The one Library window. While it is open the app has a Dock icon and a menu bar; closing it makes the app a menu-bar app again.
/// It also owns the app's main menu, installed once: the menu bar is hidden while the app is a menu-bar app, but its shortcuts,
/// such as paste in a text field, work in every window only when a main menu exists.
@MainActor
final class LibraryWindowController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    private static let frameName = "LeanMemoLibrary"
    private static let skipSeconds: TimeInterval = 15

    let window: NSWindow
    private let model: LibraryModel
    private let commands: any LibraryCommands
    private var observers: [any NSObjectProtocol] = []

    init(model: LibraryModel, commands: any LibraryCommands, artwork: BrandArtwork?) {
        self.model = model
        self.commands = commands
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: LibraryView.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = AppIdentity.displayName
        window.isReleasedWhenClosed = false
        window.contentMinSize = LibraryView.minimumSize
        window.toolbarStyle = .unified
        window.delegate = self
        let host = NSHostingController(rootView: LibraryHost(model: model, artwork: artwork))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(LibraryView.defaultSize)
        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateVisibility() }
        })
        NSApp.mainMenu = makeMainMenu()
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    var isVisible: Bool { window.isVisible }

    /// Shows the window, with `sessionID` selected when given.
    func show(sessionID: Int64? = nil) {
        if !window.isVisible { DockPresence.windowOpened() }
        model.open(selecting: sessionID)
        updateVisibility()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func setTranscriptionProgress(_ progress: Double?) {
        model.transcriptionProgress = progress
    }

    func setCapturing(_ isCapturing: Bool) {
        model.setCapturing(isCapturing)
    }

    func setStore(_ store: SessionStore?) {
        model.setStore(store)
    }

    func setAIConnected(_ isConnected: Bool) {
        model.isAIConnected = isConnected
    }

    func setNotesActivity(_ activity: [Int64: NotesActivity]) {
        model.notesActivity = activity
    }

    func setDescriptionActivity(_ activity: [Int64: DescriptionActivity]) {
        model.descriptionActivity = activity
    }

    private func updateVisibility() {
        model.setVisible(window.isVisible && window.occlusionState.contains(.visible))
    }

    func windowWillClose(_ notification: Notification) {
        model.close()
        model.setVisible(false)
        DockPresence.windowClosed()
    }

    // MARK: Menu actions

    @objc private func exportMarkdown(_ sender: Any?) {
        if let id = model.selectedID { commands.export(sessionID: id, as: .markdown) }
    }

    @objc private func exportPlainText(_ sender: Any?) {
        if let id = model.selectedID { commands.export(sessionID: id, as: .plainText) }
    }

    @objc private func showInFinder(_ sender: Any?) {
        if let id = model.selectedID { commands.showInFinder(sessionID: id) }
    }

    @objc private func focusFilter(_ sender: Any?) {
        model.focusFilter()
    }

    @objc private func showAsk(_ sender: Any?) {
        model.setAskShown(true)
    }

    @objc private func findNext(_ sender: Any?) {
        model.stepMatch(by: 1)
    }

    @objc private func findPrevious(_ sender: Any?) {
        model.stepMatch(by: -1)
    }

    @objc private func togglePlayback(_ sender: Any?) {
        model.togglePlayback()
    }

    @objc private func skipBack(_ sender: Any?) {
        model.skip(by: -Self.skipSeconds)
    }

    @objc private func skipForward(_ sender: Any?) {
        model.skip(by: Self.skipSeconds)
    }

    @objc private func showSettings(_ sender: Any?) {
        commands.showSettings(nil)
    }

    @objc private func showAbout(_ sender: Any?) {
        commands.showAbout()
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        commands.checkForUpdates()
    }

    @objc private func quit(_ sender: Any?) {
        commands.quit()
    }

    /// The keys that move the playhead are menu shortcuts, so they must give way to a text field the person is typing in.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if [#selector(showAbout(_:)), #selector(showSettings(_:)), #selector(quit(_:))].contains(item.action) { return true }
        if item.action == #selector(checkForUpdates(_:)) { return commands.canCheckForUpdates }
        guard window.isKeyWindow else { return false }
        let isTyping = window.firstResponder is NSText
        switch item.action {
        case #selector(exportMarkdown(_:)), #selector(exportPlainText(_:)), #selector(showInFinder(_:)):
            return model.selectedSession != nil && (item.action == #selector(showInFinder(_:)) || model.selectedSession?.status != .recording)
        case #selector(showAsk(_:)):
            return true
        case #selector(findNext(_:)), #selector(findPrevious(_:)):
            return model.canStepMatch
        case #selector(togglePlayback(_:)), #selector(skipBack(_:)), #selector(skipForward(_:)):
            return !isTyping && model.detail?.player == .ready
        default:
            return true
        }
    }

    // MARK: Main menu

    private static func functionKey(_ code: Int) -> String {
        UnicodeScalar(UInt32(code)).map { String(Character($0)) } ?? ""
    }

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            for item in items { menu.addItem(item) }
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.submenu = menu
            main.addItem(entry)
        }
        func item(_ key: String, _ action: Selector?, _ equivalent: String = "", _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: L10n.string(key), action: action, keyEquivalent: equivalent)
            item.keyEquivalentModifierMask = equivalent.isEmpty ? [] : modifiers
            item.target = target
            return item
        }
        add(AppIdentity.displayName, [
            item("menu.about", #selector(showAbout(_:)), target: self),
            item("menu.checkForUpdates", #selector(checkForUpdates(_:)), target: self),
            .separator(),
            item("menu.settings", #selector(showSettings(_:)), ",", target: self),
            .separator(),
            item("menu.hide", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("footer.quit", #selector(quit(_:)), "q", target: self),
        ])
        add(L10n.string("menu.file"), [
            item("library.export", #selector(exportMarkdown(_:)), "e", [.command, .shift], target: self),
            item("library.exportText", #selector(exportPlainText(_:)), target: self),
            item("row.showInFinder", #selector(showInFinder(_:)), target: self),
            .separator(),
            item("menu.close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add(L10n.string("menu.edit"), [
            item("menu.undo", Selector(("undo:")), "z"),
            item("menu.redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("menu.cut", #selector(NSText.cut(_:)), "x"),
            item("menu.copy", #selector(NSText.copy(_:)), "c"),
            item("menu.paste", #selector(NSText.paste(_:)), "v"),
            item("menu.selectAll", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("menu.find", #selector(focusFilter(_:)), "f", target: self),
            item("menu.findNext", #selector(findNext(_:)), "g", target: self),
            item("menu.findPrevious", #selector(findPrevious(_:)), "g", [.command, .shift], target: self),
            .separator(),
            item("menu.ask", #selector(showAsk(_:)), "k", target: self),
        ])
        add(L10n.string("menu.control"), [
            item("menu.playPause", #selector(togglePlayback(_:)), " ", [], target: self),
            item("player.back", #selector(skipBack(_:)), Self.functionKey(NSLeftArrowFunctionKey), [], target: self),
            item("player.forward", #selector(skipForward(_:)), Self.functionKey(NSRightArrowFunctionKey), [], target: self),
        ])
        add(L10n.string("menu.window"), [
            item("menu.minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("menu.zoom", #selector(NSWindow.performZoom(_:))),
        ])
        return main
    }
}
