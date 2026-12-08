// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import LeanMemoUI

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Renders a view to a PNG at 2×, the way the snapshot suites do, for views that have a size of their own.
@MainActor
enum SnapshotRenderer {
    static func render(
        _ view: some View, to directory: String?, as fileName: String, scheme: ColorScheme, language: String, transparent: Bool = false,
        asActiveWindow: Bool = false
    ) throws {
        let directory = try #require(directory)
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let content = view
            .background(transparent ? Color.clear : Color(nsColor: .windowBackgroundColor))
            .environment(\.brandArtwork, testArtwork)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.timeZone, .gmt)
            .environment(\.colorScheme, scheme)
            .environment(\.controlActiveState, asActiveWindow ? .key : .inactive)
        let hosting = NSHostingView(rootView: content)
        hosting.appearance = appearance
        let window = KeyWindow(contentRect: CGRect(origin: .zero, size: hosting.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.isOpaque = !transparent
        if transparent { window.backgroundColor = .clear }
        window.contentView = hosting
        if asActiveWindow {
            // An active window draws its selection and text as the person sees them; it is invisible while it is rendered.
            window.alphaValue = 0
            window.makeKeyAndOrderFront(nil)
        }
        defer { if asActiveWindow { window.orderOut(nil) } }
        for _ in 0..<4 {
            hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: .now.addingTimeInterval(0.15))
        }
        let size = hosting.bounds.size
        let representation = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        representation.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        let png = try #require(representation.representation(using: .png, properties: [:]))
        let folder = URL(filePath: directory, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appending(path: fileName))
    }
}
