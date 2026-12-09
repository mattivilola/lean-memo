// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import LeanMemoUI

private let layoutLanguages = ["en", "fi", "es"]

/// Where the controls of the Library's detail column are laid out, measured on the views the window shows.
@MainActor
@Suite struct LibraryLayoutTests {
    /// The content of the detail column starts this far from its edge.
    private let contentInset: CGFloat = 20

    /// The x of the left edge of the segmented control that is nearest the left edge of `view`, from that edge. The system draws a segmented
    /// control with an AppKit view or a SwiftUI one, by version, so the views are found by their class names.
    private func segmentedControlLeading(in view: some View, language: String) throws -> CGFloat {
        let hosting = NSHostingView(rootView: view.environment(\.locale, Locale(identifier: language)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.frame = CGRect(x: 0, y: 0, width: 760, height: 480)
        for _ in 0..<3 {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: .now.addingTimeInterval(0.05))
        }
        var leadings: [CGFloat] = []
        func collect(_ view: NSView) {
            if String(describing: type(of: view)).contains("SegmentedControl") { leadings.append(hosting.convert(view.bounds, from: view).minX) }
            for subview in view.subviews { collect(subview) }
        }
        collect(hosting)
        return try #require(leadings.min())
    }

    @Test(arguments: layoutLanguages) func theTabsStartAtTheEdgeOfTheContent(language: String) throws {
        let state = LibraryFixtures.state()
        let detail = try #require(state.detail)
        let view = SessionDetail(
            detail: detail, state: state, actions: LibraryFixtures.noActions, playback: PlaybackState(sessionID: 7, duration: 2_520),
            isRenaming: .constant(false), askToDelete: { _ in })
        #expect(try segmentedControlLeading(in: view, language: language) == contentInset)
    }

    @Test(arguments: layoutLanguages) func theScopeStartsAtTheEdgeOfTheContent(language: String) throws {
        let view = AskView(ask: LibraryFixtures.askState().ask, actions: LibraryFixtures.noActions)
        #expect(try segmentedControlLeading(in: view, language: language) == contentInset)
    }
}
