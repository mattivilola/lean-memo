// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
@Suite(.serialized) struct LibraryWindowTests {
    private func makeController() throws -> LibraryWindowController {
        let root = FileManager.default.temporaryDirectory.appending(path: "LeanMemoAppTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        _ = try store.createSession(kind: .note, appID: nil, appName: nil, title: "Note", startedAt: .now, calendar: .current)
        let model = LibraryModel(store: store, commands: FakeCommands(), defaults: .standard)
        model.open(selecting: nil)
        return LibraryWindowController(model: model, commands: FakeCommands(), artwork: nil)
    }

    @Test func windowIsCreatedWithoutBeingShown() throws {
        let controller = try makeController()
        #expect(!controller.isVisible)
    }
}

extension LibraryWindowTests {
    @Test func theSplitViewBringsItsSidebarToggleToTheUnifiedToolbar() throws {
        let controller = try makeController()
        let window = controller.window
        #expect(window.styleMask.contains(.fullSizeContentView))
        #expect(window.title == AppIdentity.displayName)
        #expect(window.contentMinSize == LibraryView.minimumSize)
        window.alphaValue = 0
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        for _ in 0..<5 { RunLoop.current.run(until: .now.addingTimeInterval(0.2)) }
        let items = window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? []
        #expect(items.contains { $0.hasSuffix("toggleSidebar") })
    }
}

extension LibraryWindowTests {
    @Test func theEditMenuHasAskWithCommandKAndItOpensTheAskView() throws {
        let controller = try makeController()
        let menu = try #require(NSApp.mainMenu)
        let ask = try #require(menu.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == L10n.string("menu.ask") })
        #expect(ask.keyEquivalent == "k")
        #expect(ask.keyEquivalentModifierMask == .command)
        #expect(ask.target === controller)
        _ = controller
    }
}
