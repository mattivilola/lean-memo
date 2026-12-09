// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoUI
import SwiftUI
import Testing
@testable import LeanMemo

@Suite struct SettingsWindowFrameTests {
    private let visible = NSRect(x: 0, y: 70, width: 1440, height: 800)
    private let chrome: CGFloat = 52

    /// A window of `height` whose top edge is at `top`.
    private func window(top: CGFloat, height: CGFloat = 300) -> NSRect {
        NSRect(x: 100, y: top - height, width: 520, height: height)
    }

    @Test func aPaneThatFitsKeepsTheTopLeftCornerAndTakesItsHeight() {
        let current = window(top: 700)
        let frame = SettingsWindowFrame.frame(paneHeight: 400, chromeHeight: chrome, current: current, visible: visible)
        #expect(frame == NSRect(x: 100, y: 700 - 452, width: 520, height: 452))
    }

    @Test func aPaneThatFitsExactlyIsNotCapped() {
        let frame = SettingsWindowFrame.frame(paneHeight: 748, chromeHeight: chrome, current: window(top: 870), visible: visible)
        #expect(frame == NSRect(x: 100, y: 70, width: 520, height: 800))
    }

    @Test func aPaneTallerThanTheScreenIsCappedToTheVisibleFrame() {
        let frame = SettingsWindowFrame.frame(paneHeight: 2_000, chromeHeight: chrome, current: window(top: 870), visible: visible)
        #expect(frame == NSRect(x: 100, y: 70, width: 520, height: 800))
    }

    @Test func aTallPaneMovesTheWindowUpToTheTopOfTheVisibleFrame() {
        let frame = SettingsWindowFrame.frame(paneHeight: 2_000, chromeHeight: chrome, current: window(top: 600), visible: visible)
        #expect(frame.height == 800)
        #expect(frame.minY == visible.minY)
        #expect(frame.maxY == visible.maxY)
    }

    @Test func aWindowLowOnTheScreenMovesUpUntilItFits() {
        let frame = SettingsWindowFrame.frame(paneHeight: 600, chromeHeight: chrome, current: window(top: 300), visible: visible)
        #expect(frame == NSRect(x: 100, y: 70, width: 520, height: 652))
    }

    @Test func aWindowAboveTheVisibleFrameMovesDown() {
        let frame = SettingsWindowFrame.frame(paneHeight: 400, chromeHeight: chrome, current: window(top: 950), visible: visible)
        #expect(frame == NSRect(x: 100, y: 870 - 452, width: 520, height: 452))
    }

    @Test func theResultNeverLeavesTheVisibleFrameVertically() {
        let screens = [visible, NSRect(x: -1_920, y: -1_080, width: 1_920, height: 1_050), NSRect(x: 0, y: 0, width: 1_280, height: 650)]
        for screen in screens {
            for paneHeight: CGFloat in [0, 200, 640, 1_500] {
                for top in stride(from: screen.minY - 200, through: screen.maxY + 200, by: 150) {
                    let frame = SettingsWindowFrame.frame(paneHeight: paneHeight, chromeHeight: chrome, current: window(top: top), visible: screen)
                    #expect(frame.minY >= screen.minY && frame.maxY <= screen.maxY)
                    #expect(frame.height <= screen.height)
                    #expect(frame.minX == 100 && frame.width == 520)
                }
            }
        }
    }

    @Test func withoutAScreenThePaneKeepsItsFullHeight() {
        let frame = SettingsWindowFrame.frame(paneHeight: 2_000, chromeHeight: chrome, current: window(top: 600), visible: nil)
        #expect(frame == NSRect(x: 100, y: 600 - 2_052, width: 520, height: 2_052))
    }
}

@MainActor
@Suite struct SettingsScrollViewTests {
    private let clip = NSSize(width: 520, height: 400)

    private func makePane(height: CGFloat) -> NSHostingView<some View> {
        let pane = NSHostingView(rootView: Color.red.frame(width: clip.width, height: height))
        pane.frame = NSRect(x: 0, y: 0, width: clip.width, height: height)
        return pane
    }

    private func makeScrollView() -> SettingsScrollView {
        let scrollView = SettingsScrollView()
        scrollView.frame = NSRect(origin: .zero, size: clip)
        return scrollView
    }

    @Test func aTallPaneStartsAtItsTopAndScrolls() {
        let scrollView = makeScrollView()
        let pane = makePane(height: 1_500)
        scrollView.show(pane)
        scrollView.layoutSubtreeIfNeeded()
        #expect(pane.isFlipped)
        #expect(scrollView.documentVisibleRect == NSRect(x: 0, y: 0, width: 520, height: 400))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 300))
        #expect(scrollView.documentVisibleRect.minY == 300)
    }

    @Test func showingAPaneAgainScrollsBackToTheTop() {
        let scrollView = makeScrollView()
        let pane = makePane(height: 1_500)
        scrollView.show(pane)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scrollView.show(pane)
        #expect(scrollView.documentVisibleRect.minY == 0)
        let other = makePane(height: 900)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scrollView.show(other)
        #expect(scrollView.documentView === other)
        #expect(scrollView.documentVisibleRect.minY == 0)
    }

    @Test func aShortPaneStaysAtTheTop() {
        let scrollView = makeScrollView()
        let pane = makePane(height: 200)
        scrollView.show(pane)
        scrollView.layoutSubtreeIfNeeded()
        #expect(scrollView.contentView.isFlipped)
        #expect(scrollView.contentView.bounds.minY == 0)
        #expect(pane.frame.minY == 0)
    }
}

private let toolbarLanguages = ["en", "fi", "es"]

@MainActor
@Suite(.serialized) struct SettingsToolbarTests {
    /// How many tabs a Settings window of `width` shows before the toolbar's overflow chevron. The window is on screen but invisible while
    /// the toolbar lays itself out; it reports what it shows, so nothing here is computed from the size of the labels.
    private func visibleTabs(in language: String, width: CGFloat) -> Int {
        let tabs = SettingsToolbar(locale: Locale(identifier: language))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        tabs.install(in: window)
        tabs.select(.general)
        window.alphaValue = 0
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        for _ in 0..<5 { RunLoop.current.run(until: .now.addingTimeInterval(0.05)) }
        return tabs.toolbar.visibleItems?.count ?? 0
    }

    @Test(arguments: toolbarLanguages) func everyTabIsVisibleInTheSettingsWindow(language: String) {
        #expect(visibleTabs(in: language, width: SettingsLayout.windowWidth) == SettingsPane.allCases.count)
    }
}
