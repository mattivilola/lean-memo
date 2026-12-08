// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct HotkeyTests {
    @Test func defaults() {
        #expect(Hotkey.defaults[.toggleNote] == Hotkey(keyCode: 45, modifiers: [.control, .option]))
        #expect(Hotkey.defaults[.pause] == Hotkey(keyCode: 35, modifiers: [.control, .option]))
        #expect(Hotkey.defaults[.muteMic] == Hotkey(keyCode: 46, modifiers: [.control, .option]))
        #expect(Hotkey.defaults[.screenshot] == Hotkey(keyCode: 1, modifiers: [.control, .option]))
        #expect(Set(Hotkey.defaults.keys) == Set(HotkeyAction.allCases))
        #expect(Hotkey.defaults.values.allSatisfy { $0.isValid })
        #expect(Hotkey.conflicts(in: Hotkey.defaults).isEmpty)
    }

    @Test func validityNeedsControlOptionOrCommand() {
        #expect(!Hotkey(keyCode: 1, modifiers: []).isValid)
        #expect(!Hotkey(keyCode: 1, modifiers: [.shift]).isValid)
        #expect(Hotkey(keyCode: 1, modifiers: [.shift, .command]).isValid)
        #expect(Hotkey(keyCode: 1, modifiers: [.control]).isValid)
        #expect(Hotkey(keyCode: 1, modifiers: [.option]).isValid)
    }

    @Test func detectsConflicts() {
        let shared = Hotkey(keyCode: 5, modifiers: [.command])
        let bindings: [HotkeyAction: Hotkey] = [
            .toggleNote: shared, .pause: shared, .muteMic: Hotkey(keyCode: 6, modifiers: [.command]),
        ]
        let conflicts = Hotkey.conflicts(in: bindings)
        #expect(conflicts.count == 1)
        #expect(conflicts[shared] == [.toggleNote, .pause])
    }

    @Test func codingRoundTrip() throws {
        let hotkey = Hotkey(keyCode: 45, modifiers: [.control, .shift])
        let data = try JSONEncoder().encode(hotkey)
        let decoded = try JSONDecoder().decode(Hotkey.self, from: data)
        #expect(decoded == hotkey)
        #expect(hotkey.modifiers.rawValue == 0b101)
    }
}
