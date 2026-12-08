// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

public enum HotkeyAction: String, CaseIterable, Codable, Sendable {
    case toggleNote, pause, muteMic, screenshot
}

public struct Hotkey: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: UInt8

        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let defaults: [HotkeyAction: Hotkey] = [
        .toggleNote: Hotkey(keyCode: 45, modifiers: [.control, .option]),
        .pause: Hotkey(keyCode: 35, modifiers: [.control, .option]),
        .muteMic: Hotkey(keyCode: 46, modifiers: [.control, .option]),
        .screenshot: Hotkey(keyCode: 1, modifiers: [.control, .option]),
    ]

    /// A global shortcut needs at least one of control, option or command.
    public var isValid: Bool {
        !modifiers.isDisjoint(with: [.control, .option, .command])
    }

    /// Hotkeys bound to more than one action.
    public static func conflicts(in bindings: [HotkeyAction: Hotkey]) -> [Hotkey: [HotkeyAction]] {
        var byHotkey: [Hotkey: [HotkeyAction]] = [:]
        for action in HotkeyAction.allCases {
            if let hotkey = bindings[action] {
                byHotkey[hotkey, default: []].append(action)
            }
        }
        return byHotkey.filter { $0.value.count > 1 }
    }
}
