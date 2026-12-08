// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import Testing
@testable import LeanMemoUI

@MainActor
@Suite struct HotkeyDisplayTests {
    @Test func modifiersFollowTheMacOrder() {
        let all: Hotkey.Modifiers = [.command, .shift, .option, .control]
        #expect(HotkeyDisplay.string(for: Hotkey(keyCode: 49, modifiers: all)) == "⌃⌥⇧⌘Space")
    }

    @Test func nonPrintingKeysHaveNames() {
        #expect(HotkeyDisplay.string(for: Hotkey(keyCode: 96, modifiers: [.command])) == "⌘F5")
        #expect(HotkeyDisplay.string(for: Hotkey(keyCode: 123, modifiers: [.control])) == "⌃←")
        #expect(HotkeyDisplay.string(for: Hotkey(keyCode: 36, modifiers: [.option])) == "⌥↩")
    }

    @Test func letterKeysUseTheCurrentLayoutInCapitals() {
        let display = HotkeyDisplay.string(for: Hotkey(keyCode: 45, modifiers: [.control, .option]))
        #expect(display.hasPrefix("⌃⌥"))
        #expect(display.dropFirst(2).count == 1)
        #expect(display.dropFirst(2) == display.dropFirst(2).uppercased())
    }
}
