// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoUI
import SwiftUI

/// The menu-bar artwork from `Contents/Resources/menubar`, all 18 × 18 pt.
@MainActor
enum MenuBarArtwork {
    private static let size = NSSize(width: 18, height: 18)
    private static let ringRadius: CGFloat = 7.025
    private static let ringWidth: CGFloat = 1.55
    private static var cache: [String: NSImage] = [:]

    static let processingFrameCount = 6

    /// Black-and-alpha artwork is a template the system tints; coloured artwork is used as is.
    static func image(named name: String, isTemplate: Bool) -> NSImage? {
        let key = "\(name)-\(isTemplate)"
        if let cached = cache[key] { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: "pdf", subdirectory: "menubar"),
            let image = NSImage(contentsOf: url)
        else { return nil }
        image.size = size
        image.isTemplate = isTemplate
        cache[key] = image
        return image
    }

    /// The icon states the welcome guide draws on a dark menu bar, or nil when the artwork is missing from the app.
    static var guideIcons: MenuBarIcons? {
        guard let idle = image(named: "idle", isTemplate: true), let detected = detected(remaining: 0.6),
            let recording = image(named: "recording-on-dark", isTemplate: false), let paused = image(named: "paused-on-dark", isTemplate: false),
            let muted = image(named: "muted-on-dark", isTemplate: false)
        else { return nil }
        return MenuBarIcons(
            idle: Image(nsImage: idle), detected: Image(nsImage: detected), recording: Image(nsImage: recording),
            paused: Image(nsImage: paused), muted: Image(nsImage: muted))
    }

    static func processingFrame(_ index: Int) -> NSImage? {
        image(named: "processing-\(index % processingFrameCount + 1)", isTemplate: true)
    }

    /// The detected glyph with its countdown ring drained to `remaining`, a fraction from 0 to 1.
    static func detected(remaining: Double) -> NSImage? {
        guard let glyph = image(named: "detected-glyph", isTemplate: true) else { return nil }
        let fraction = min(max(remaining, 0), 1)
        let image = NSImage(size: size, flipped: false) { rect in
            glyph.draw(in: rect)
            guard fraction > 0 else { return true }
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let path = NSBezierPath()
            if fraction >= 1 {
                path.appendOval(in: NSRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
            } else {
                path.appendArc(withCenter: center, radius: ringRadius, startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
            }
            path.lineWidth = ringWidth
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
