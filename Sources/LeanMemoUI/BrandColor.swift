// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import SwiftUI

/// The brand and state colours from `branding/tokens.json`, resolved per appearance.
public enum BrandColor {
    public static let accent = dynamic(light: 0x6332AD, dark: 0xCCADFF)
    public static let accentInk = dynamic(light: 0xFFFFFF, dark: 0x211038)
    public static let recording = dynamic(light: 0xC72736, dark: 0xFF6169)
    public static let paused = dynamic(light: 0x934A08, dark: 0xFFBB68)
    public static let attention = dynamic(light: 0x382851, dark: 0xE2D6F8)
    public static let processing = dynamic(light: 0x382851, dark: 0xE2D6F8)

    /// The always-dark palette of the floating panels, which are small pieces of the icon's screen.
    public enum Screen {
        public static let deep = fixed(0x0F0B17)
        public static let soft = fixed(0x21172F)
        public static let page = fixed(0x151021)
        public static let ink = fixed(0xF0E7FF)
        public static let muted = fixed(0xB6A6CE)
        public static let line = fixed(0x413252)
        public static let accent = fixed(0xCCADFF)
        public static let accentInk = fixed(0x211038)
        public static let recording = fixed(0xFF6169)
        public static let paused = fixed(0xFFBB68)
        /// The light-mode accent, used for the violet glow around a panel.
        public static let glow = fixed(0x6332AD)

        private static func fixed(_ hex: UInt32) -> Color {
            Color(nsColor: NSColor(srgbHex: hex))
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbHex: dark) : NSColor(srgbHex: light)
        })
    }
}

private extension NSColor {
    convenience init(srgbHex hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
