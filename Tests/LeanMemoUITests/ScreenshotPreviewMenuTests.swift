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
        let viewer = ScreenshotViewer(pasteboard: board)
        defer { viewer.close() }
        viewer.display(urls[0], in: urls)
        let menu = try #require(viewer.imageView.menu)
        #expect(menu.items.map(\.action) == [#selector(ScreenshotViewer.copyImage), #selector(ScreenshotViewer.saveImage)])
        for (offset, index) in [(-1, 0), (1, 1), (1, 2), (1, 2), (-1, 1), (-1, 0)] {
            viewer.move(by: offset)
            #expect(viewer.currentURL == urls[index])
            #expect(viewer.imageView.menu === menu)
            menu.performActionForItem(at: 0)
            let copied = try #require(NSImage(pasteboard: board))
            #expect(copied.representations.first?.pixelsWide == widths[index])
        }

        viewer.move(by: 1)
        let saved = directory.appending(path: "saved.heic")
        try ScreenshotViewer.saveOriginal(try #require(viewer.currentURL), to: saved)
        #expect(try Data(contentsOf: saved) == Data(contentsOf: urls[1]))
        let missing = directory.appending(path: "missing.heic")
        viewer.display(missing, in: [missing])
        #expect(viewer.imageView.image == nil)
        #expect(!viewer.copyButton.isEnabled)
        let before = board.changeCount
        viewer.copyImage()
        #expect(board.changeCount == before)
    }

    @Test func horizontalGesturesPageOnceAndIgnoreMomentumAndVerticalMotion() {
        var paging = ScreenshotPaging()
        func step(_ x: CGFloat, _ phase: NSEvent.Phase, y: CGFloat = 0, momentum: NSEvent.Phase = [], time: TimeInterval = 1) -> Int {
            paging.step(x: x, y: y, phase: phase, momentum: momentum, precise: true, time: time)
        }
        #expect(step(-10, .began) == 0)
        #expect(step(-35, .changed) == 1)
        #expect(step(-50, .changed) == 0)
        #expect(step(-60, [], momentum: .changed) == 0)
        #expect(step(50, .began, y: 80) == 0)
        #expect(step(45, .changed) == -1)
        #expect(step(-20, [], time: 2) == 0)
        #expect(step(-25, [], time: 2.1) == 1)
    }
}
