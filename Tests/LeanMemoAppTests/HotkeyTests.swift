// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Carbon.HIToolbox
import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
@Suite struct HotkeyTests {
    private let defaults = Hotkey.defaults

    @Test func aShortcutNeedsControlOptionOrCommand() {
        let plain = Hotkey(keyCode: 0, modifiers: [.shift])
        #expect(ShortcutRejection.validating(plain, for: .pause, among: defaults) == .needsModifier)
    }

    @Test func aShortcutOfAnotherActionIsAConflict() {
        let taken = defaults[.toggleNote] ?? Hotkey(keyCode: 0, modifiers: [])
        #expect(ShortcutRejection.validating(taken, for: .pause, among: defaults) == .conflict(.toggleNote))
        #expect(ShortcutRejection.validating(taken, for: .toggleNote, among: defaults) == nil)
    }

    @Test func aFreeValidShortcutPasses() {
        #expect(ShortcutRejection.validating(Hotkey(keyCode: 0, modifiers: [.command, .control]), for: .pause, among: defaults) == nil)
    }

    /// Key code 79 is F18, which no keyboard layout types.
    private let first = Hotkey(keyCode: 79, modifiers: [.control, .option, .shift, .command])
    private let second = Hotkey(keyCode: 80, modifiers: [.control, .option, .shift, .command])

    @Test func registersAndReplacesBindings() {
        let keys = GlobalHotKeys()
        #expect(keys.apply([.toggleNote: first, .pause: second]).isEmpty)
        #expect(keys.apply([.toggleNote: second, .pause: first]).isEmpty)
        #expect(keys.apply([:]).isEmpty)
    }

    @Test func aShortcutAlreadyTakenIsReported() {
        let keys = GlobalHotKeys()
        let other = GlobalHotKeys()
        #expect(keys.apply([.toggleNote: first]).isEmpty)
        let failures = other.apply([.pause: first])
        #expect(failures[.pause] == OSStatus(eventHotKeyExistsErr))
        keys.apply([:])
        #expect(other.apply([.pause: first]).isEmpty)
    }

    @Test func suspendingReleasesTheShortcutsAndResumingRestoresThem() {
        let keys = GlobalHotKeys()
        let other = GlobalHotKeys()
        keys.apply([.toggleNote: first])
        keys.setSuspended(true)
        #expect(other.apply([.pause: first]).isEmpty)
        other.apply([:])
        keys.setSuspended(false)
        #expect(other.apply([.pause: first])[.pause] == OSStatus(eventHotKeyExistsErr))
        keys.apply([:])
    }
}
