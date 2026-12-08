// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import SwiftUI
import Testing
@testable import LeanMemoUI

private let outputDirectory = ProcessInfo.processInfo.environment["LEANMEMO_WEBSITE_SCREENSHOTS"]

/// Renders the images for the website from the real views, with a transparent background.
@MainActor
@Suite(.enabled(if: outputDirectory != nil)) struct WebsiteScreenshotTests {
    private let popoverActions = PopoverActions(
        startNote: {}, recordLiveCall: {}, stop: {}, pause: {}, resume: {}, toggleMicrophoneMute: {}, turnOn: {}, turnOff: {},
        quit: {}, openRecordingsFolder: {}, openPrivacySettings: { _ in }, showSettings: {}, showFolderSetting: {}, dismiss: { _ in },
        showInFinder: { _ in }, rename: { _, _ in }, delete: { _ in },
        showLibrary: {}, showSession: { _ in })
    private let bannerActions = BannerActions(skip: {}, recordNow: {}, neverRecord: {}, copyConsentLine: {}, close: {})
    private let indicatorActions = RecordingIndicatorActions(stop: {}, pause: {}, resume: {}, toggleMicrophoneMute: {})
    private let meter = LiveMeter(elapsed: 754, microphoneLevel: 0.35, systemLevel: 0.2)

    private var state: PopoverState {
        let morning = Date(timeIntervalSince1970: 1_796_731_200)
        return PopoverState(
            status: .recording(app: "Microsoft Teams", isMicrophoneMuted: false),
            sessions: [
                SessionRowState(id: 3, title: "Note", startedAt: morning.addingTimeInterval(3 * 3_600), duration: 300),
                SessionRowState(id: 2, title: "Supplier call", startedAt: morning.addingTimeInterval(3_600), duration: 2_460),
                SessionRowState(id: 1, title: "Weekly planning", startedAt: morning, duration: 1_500),
            ],
            shortcuts: PopoverState.Shortcuts(toggleNote: "⌃⌥N", pause: "⌃⌥P", muteMicrophone: "⌃⌥M"))
    }

    @Test func renderWebsiteImages() throws {
        for scheme in [ColorScheme.light, .dark] {
            let popover = PopoverView(state: state, actions: popoverActions, meter: meter)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
                .padding(40)
            try render(popover, as: "popover-recording-\(scheme == .dark ? "dark" : "light")", scheme: scheme)
        }
        try render(
            BannerView(
                state: .countdown(app: "Microsoft Teams", deadline: .now.addingTimeInterval(3.5)), actions: bannerActions,
                animatesAppearance: false),
            as: "banner-countdown", scheme: .dark)
        try render(
            BannerView(state: .recordingStarted(app: "Microsoft Teams"), actions: bannerActions, animatesAppearance: false),
            as: "banner-recording", scheme: .dark)
        try render(RecordingIndicatorView(state: .recording, meter: meter, actions: indicatorActions), as: "indicator-recording", scheme: .dark)
        try render(
            LaunchNoticeView(state: LaunchNoticeState(isEnabled: true, showsPointer: true, pointerOffset: 70), dismiss: {}, animatesAppearance: false),
            as: "launch-notice", scheme: .dark)
    }

    /// The Library window, 1040 × 680 points, with a transcript being played.
    @Test func renderLibraryImages() throws {
        for scheme in [ColorScheme.light, .dark] {
            let playback = PlaybackState(
                sessionID: LibraryFixtures.planning.id, isPlaying: true, position: 66, duration: 2_520, paragraphs: LibraryFixtures.paragraphs)
            let titleBar = 44.0
            let state = LibraryFixtures.state()
            let library = VStack(spacing: 0) {
                // The window's title bar is not part of the view; its buttons and title stand in for it.
                ZStack {
                    Text("Lean Memo").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) {
                            Circle().fill($0).frame(width: 12, height: 12)
                        }
                        Spacer()
                    }
                    .padding(.leading, 18)
                }
                .frame(height: titleBar)
                Divider()
                // The two columns without the split view, whose translucent sidebar only draws on screen.
                HStack(spacing: 0) {
                    SessionList(state: state, actions: LibraryFixtures.noActions, rename: { _ in }, askToDelete: { _ in })
                        .frame(width: 280)
                        .background(Color.primary.opacity(0.05))
                    Divider()
                    if let detail = state.detail {
                        SessionDetail(
                            detail: detail, state: state, actions: LibraryFixtures.noActions, playback: playback, isRenaming: .constant(false),
                            askToDelete: { _ in })
                    }
                }
            }
            .frame(width: LibraryView.defaultSize.width, height: LibraryView.defaultSize.height)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            try SnapshotRenderer.render(
                library, to: outputDirectory, as: "library-transcript-\(scheme == .dark ? "dark" : "light").png", scheme: scheme, language: "en",
                transparent: true, asActiveWindow: true)
        }
    }

    private func render(_ view: some View, as name: String, scheme: ColorScheme) throws {
        let directory = try #require(outputDirectory)
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let content = view
            .environment(\.brandArtwork, testArtwork)
            .environment(\.locale, Locale(identifier: "en"))
            .environment(\.timeZone, .gmt)
            .environment(\.colorScheme, scheme)
        let hosting = NSHostingView(rootView: content)
        hosting.appearance = appearance
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: hosting.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        for _ in 0..<3 {
            hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: .now.addingTimeInterval(0.1))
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
        try png.write(to: folder.appending(path: "\(name).png"))
    }
}
