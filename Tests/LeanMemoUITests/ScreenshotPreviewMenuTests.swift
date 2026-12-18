// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LeanMemoUI

@MainActor
@Suite struct ScreenshotPreviewMenuTests {
    @Test func copyFollowsThePreviewInBothDirections() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let widths = [640, 800, 960]
        let urls = try widths.map { width in
            let url = directory.appending(path: "screenshot-\(width).heic")
            let image = try #require(testPicture(accent: (0.4, 0.2, 0.7), width: width, height: 600))
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            try #require(CGImageDestinationFinalize(destination))
            return url
        }

        // NSMenu dispatches its target-action through NSApp, even in a SwiftPM test process.
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let preview = ScreenshotPreviewMenu(urls: urls, title: "Copy Image", pasteboard: board)
        for index in [0, 1, 2, 1, 0] {
            let menu = NSMenu()
            let item = try #require(preview.copyItem(for: urls[index]))
            menu.addItem(item)
            menu.performActionForItem(at: 0)
            let copied = try #require(NSImage(pasteboard: board))
            #expect(copied.representations.first?.pixelsWide == widths[index])
        }
        #expect(preview.copyItem(for: nil) == nil)
        #expect(preview.copyItem(for: directory.appending(path: "another-meeting.heic")) == nil)
    }
}
