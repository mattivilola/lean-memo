// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import CoreGraphics
import SwiftUI
@testable import LeanMemoUI

/// The brand images from the repository's `branding` folder, for rendering views outside the app.
@MainActor let testArtwork: BrandArtwork? = {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    func menuBar(_ name: String) -> NSImage? { NSImage(contentsOf: root.appending(path: "branding/approved/menubar/\(name).pdf")) }
    guard let icon = NSImage(contentsOf: root.appending(path: "branding/approved/crt-family/lean-memo/icon-256.png")),
        let glyph = menuBar("idle"), let detected = menuBar("detected"), let recording = menuBar("recording-on-dark"),
        let paused = menuBar("paused-on-dark"), let muted = menuBar("muted-on-dark")
    else { return nil }
    let icons = MenuBarIcons(
        idle: Image(nsImage: glyph), detected: Image(nsImage: detected), recording: Image(nsImage: recording), paused: Image(nsImage: paused),
        muted: Image(nsImage: muted))
    return BrandArtwork(appIcon: Image(nsImage: icon), symbol: Image(nsImage: glyph), menuBar: icons)
}()

/// An invented presentation slide with a title, a few lines and a bar chart in an accent colour, standing in for a screenshot.
func testPicture(accent: (red: CGFloat, green: CGFloat, blue: CGFloat), width: Int = 1_280, height: Int = 800) -> CGImage? {
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    func fill(_ rect: CGRect, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, radius: CGFloat = 0) {
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }
    let top = CGFloat(height)
    fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: top), 0.96, 0.95, 0.98)
    fill(CGRect(x: 0, y: top - 100, width: CGFloat(width), height: 100), accent.red, accent.green, accent.blue)
    fill(CGRect(x: 80, y: top - 74, width: 520, height: 36), 0.95, 0.91, 1, radius: 8)
    for (row, length) in [620, 540, 580, 380].enumerated() {
        let y = top - 240 - CGFloat(row * 90)
        fill(CGRect(x: 80, y: y, width: 16, height: 16), accent.red, accent.green, accent.blue, radius: 8)
        fill(CGRect(x: 120, y: y - 4, width: CGFloat(length), height: 24), 0.78, 0.76, 0.84, radius: 12)
    }
    for (index, bar) in [180, 260, 220, 340, 400].enumerated() {
        fill(CGRect(x: CGFloat(width - 460 + index * 80), y: 180, width: 52, height: CGFloat(bar)), accent.red, accent.green, accent.blue, radius: 6)
    }
    fill(CGRect(x: CGFloat(width - 480), y: 168, width: 440, height: 6), 0.7, 0.68, 0.76)
    return context.makeImage()
}

/// The slide of `testPicture` in violet.
let testSlide: CGImage? = testPicture(accent: (0.39, 0.20, 0.68))
