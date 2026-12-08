// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import Carbon.HIToolbox
import LeanMemoCore

/// Shortcut strings such as ⌃⌥N for the current keyboard layout.
@MainActor
public enum HotkeyDisplay {
    public static func string(for hotkey: Hotkey) -> String {
        var result = ""
        if hotkey.modifiers.contains(.control) { result += "⌃" }
        if hotkey.modifiers.contains(.option) { result += "⌥" }
        if hotkey.modifiers.contains(.shift) { result += "⇧" }
        if hotkey.modifiers.contains(.command) { result += "⌘" }
        return result + (named[hotkey.keyCode] ?? printable(hotkey.keyCode) ?? "#\(hotkey.keyCode)")
    }

    private static let named: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 71: "⌧", 76: "⌤", 114: "Help", 115: "↖", 116: "⇞", 117: "⌦", 119: "↘",
        121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16",
        64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    /// The character the key types without modifiers on the current layout, in capitals.
    private static func printable(_ keyCode: UInt16) -> String? {
        let sources = [TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()]
        for source in sources {
            guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
            guard let bytes = CFDataGetBytePtr(data) else { continue }
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
                UCKeyTranslate(
                    layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                    &deadKeys, characters.count, &length, &characters)
            }
            guard status == noErr, length > 0 else { continue }
            let text = String(utf16CodeUnits: characters, count: length).uppercased()
            if !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return text }
        }
        return nil
    }
}
