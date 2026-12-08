// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import LeanMemoUI

@MainActor
@Suite struct BrandColorTests {
    private typealias Tokens = [String: [String: [String: String]]]

    private func loadTokens() throws -> Tokens {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "branding/tokens.json")
        return try JSONDecoder().decode(Tokens.self, from: Data(contentsOf: url))
    }

    private func hex(of color: Color, appearance: NSAppearance.Name) throws -> String {
        let nsAppearance = try #require(NSAppearance(named: appearance))
        var result = ""
        nsAppearance.performAsCurrentDrawingAppearance {
            let rgb = NSColor(color).usingColorSpace(.sRGB) ?? .clear
            result = String(
                format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()),
                Int((rgb.blueComponent * 255).rounded()))
        }
        return result
    }

    @Test func screenColorsMatchTheDarkBrandTokens() throws {
        let tokens = try loadTokens()
        let colors: [(group: String, name: String, color: Color)] = [
            ("web", "deep", BrandColor.Screen.deep),
            ("web", "soft", BrandColor.Screen.soft),
            ("web", "page", BrandColor.Screen.page),
            ("web", "ink", BrandColor.Screen.ink),
            ("web", "muted", BrandColor.Screen.muted),
            ("web", "line", BrandColor.Screen.line),
            ("brand", "accent", BrandColor.Screen.accent),
            ("brand", "accentInk", BrandColor.Screen.accentInk),
            ("state", "recording", BrandColor.Screen.recording),
            ("state", "paused", BrandColor.Screen.paused),
        ]
        for (group, name, color) in colors {
            let token = try #require(tokens[group]?[name], "missing token \(group).\(name)")
            #expect(try hex(of: color, appearance: .aqua) == token["dark"], "\(name) in light appearance")
            #expect(try hex(of: color, appearance: .darkAqua) == token["dark"], "\(name) in dark appearance")
        }
        #expect(try hex(of: BrandColor.Screen.glow, appearance: .aqua) == tokens["brand"]?["accent"]?["light"])
    }

    @Test func colorsMatchTheBrandTokens() throws {
        let tokens = try loadTokens()
        let colors: [(group: String, name: String, color: Color)] = [
            ("brand", "accent", BrandColor.accent),
            ("brand", "accentInk", BrandColor.accentInk),
            ("state", "recording", BrandColor.recording),
            ("state", "paused", BrandColor.paused),
            ("state", "attention", BrandColor.attention),
            ("state", "processing", BrandColor.processing),
        ]
        for (group, name, color) in colors {
            let token = try #require(tokens[group]?[name], "missing token \(group).\(name)")
            #expect(try hex(of: color, appearance: .aqua) == token["light"], "\(name) light")
            #expect(try hex(of: color, appearance: .darkAqua) == token["dark"], "\(name) dark")
        }
    }
}
