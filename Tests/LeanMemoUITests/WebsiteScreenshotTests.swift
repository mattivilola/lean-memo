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
        quit: {}, openRecordingsFolder: {}, openPrivacySettings: { _ in }, showSettings: {}, showFolderSetting: {},
        showStorageSetting: {}, dismiss: { _ in },
        showInFinder: { _ in }, rename: { _, _ in }, delete: { _ in }, buyLicense: {}, showLicenseSettings: {}, takeScreenshot: {},
        retryTranscript: { _ in }, showTranscriptionSettings: {}, dismissSpeechModelPrompt: {},
        showLibrary: {}, showSession: { _ in }, checkForUpdates: {}, toggleAutomaticScreenshots: {})
    private let bannerActions = BannerActions(skip: {}, recordNow: {}, neverRecord: {}, copyConsentLine: {}, close: {})
    private let indicatorActions = RecordingIndicatorActions(
        stop: {}, pause: {}, resume: {}, toggleMicrophoneMute: {}, takeScreenshot: {},
        toggleAutomaticScreenshots: {})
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
            shortcuts: PopoverState.Shortcuts(toggleNote: "⌃⌥N", pause: "⌃⌥P", muteMicrophone: "⌃⌥M", screenshot: "⌃⌥S"))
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
        for scheme in [ColorScheme.light, .dark] {
            let pane = StoragePane(
                state: StoragePaneState(
                    usage: StorageUsage(
                        audioBytes: 1_240_000_000, screenshotBytes: 342_000_000, databaseBytes: 18_500_000, otherBytes: 0,
                        volumeFreeBytes: 187_400_000_000, volumeTotalBytes: 494_400_000_000, volumeName: "Macintosh HD"),
                    isMeasuring: false, retention: .days90, age: .days90,
                    preview: CleanUp.Preview(count: 12, audioBytes: 986_000_000, screenshotBytes: 210_000_000)),
                actions: StoragePaneActions(appeared: {}, disappeared: {}, setAge: { _ in }, cleanUp: { _ in }, setRetention: { _ in }))
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
                .padding(40)
            try render(pane, as: "storage-pane-\(scheme == .dark ? "dark" : "light")", scheme: scheme)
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
        try render(
            ScreenshotNoticeView(
                state: ScreenshotNoticeState(kind: .saved, thumbnail: testSlide, sessionTitle: "Supplier call"),
                actions: ScreenshotNoticeActions(showInFinder: {}, delete: {}, openSystemSettings: {}, hoverChanged: { _ in }, dismiss: {}),
                animatesAppearance: false),
            as: "screenshot-notice", scheme: .dark)
    }

    /// The second step of the welcome guide, which shows how the person sees that a call is recorded.
    @Test func renderWelcomeGuide() throws {
        let steps = WelcomeStep.allCases
        let state = WelcomeGuideState(
            flow: WelcomeFlow(steps: steps, index: 1),
            permissions: WelcomePermissionsState(microphone: .allowed, systemAudio: .asked, screenRecording: .allowed),
            folder: WelcomeFolderState(folderPath: "", isCloudSynced: false, canChangeFolder: true, isMoving: false, fileVault: .on),
            model: TranscriptionPaneState(modelName: "", modelBytes: 0, model: .installed, language: .auto, vocabulary: ""),
            calls: WelcomeCallsState(autoRecord: true, consentLine: ""), openAtLogin: OpenAtLoginState(isOn: false),
            updates: AutomaticUpdatesState(isAvailable: true, isOn: true), shortcuts: [],
            license: LicensePaneState(form: .unlicensed))
        let actions = WelcomeGuideActions(
            back: {}, next: {}, close: {},
            permissions: WelcomePermissionsActions(
                allowMicrophone: {}, allowSystemAudio: {}, allowScreenRecording: {}, openMicrophoneSettings: {}, openSystemAudioSettings: {}),
            changeFolder: {}, showFolderInFinder: {}, openFileVaultSettings: {},
            transcription: TranscriptionPaneActions(
                download: {}, cancelDownload: {}, deleteModel: {}, setLanguage: { _ in }, setVocabulary: { _ in }),
            setAutoRecord: { _ in }, copyConsentLine: {}, setOpenAtLogin: { _ in }, openLoginItemsSettings: {}, setAutomaticUpdates: { _ in },
            showShortcutSettings: {},
            license: LicensePaneActions(
                activate: { _ in }, buy: {}, openLicenseFile: {}, check: {}, manageDevices: {}, buyOfficialBuild: {}, appeared: {}),
            refresh: {})
        for scheme in [ColorScheme.light, .dark] {
            let window = WelcomeGuideView(state: state, actions: actions)
                .environment(\.holdsIllustrationsStill, true)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
                .padding(40)
            try render(window, as: "welcome-\(scheme == .dark ? "dark" : "light")", scheme: scheme)
        }
    }

    /// The Privacy pane of the official build, which is the one that lists the licence check.
    @Test func renderPrivacyPane() throws {
        let pane = PrivacyPane(
            state: PrivacyPaneState(
                microphone: .allowed, systemAudio: .unknown, folderPath: "/Users/anna/Library/Application Support/Lean Memo",
                flavor: .official),
            actions: PrivacyPaneActions(
                openMicrophoneSettings: {}, openSystemAudioSettings: {}, openLocationSettings: {}, openCalendarSettings: {}, appeared: {}))
        for scheme in [ColorScheme.light, .dark] {
            let framed = pane
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
                .padding(40)
            try render(framed, as: "privacy-pane-\(scheme == .dark ? "dark" : "light")", scheme: scheme)
        }
    }

    /// The Library window, 1040 × 680 points, with a transcript being played.
    @Test func renderLibraryImages() throws {
        for scheme in [ColorScheme.light, .dark] {
            let playback = PlaybackState(
                sessionID: LibraryFixtures.planning.id, isPlaying: true, position: 66, duration: 2_520, paragraphs: LibraryFixtures.paragraphs)
            try renderLibrary(LibraryFixtures.state(), playback: playback, as: "library-transcript", scheme: scheme)
        }
    }

    /// The Library window with "budget" typed into the search field: sessions found by title and by what was said.
    @Test func renderLibrarySearchImages() throws {
        for scheme in [ColorScheme.light, .dark] {
            let paragraphs = TranscriptParagraph.merging(LibraryFixtures.searchTranscripts[LibraryFixtures.planning.id] ?? [])
            let playback = PlaybackState(sessionID: LibraryFixtures.planning.id, position: 0, duration: 2_520, paragraphs: paragraphs)
            try renderLibrary(LibraryFixtures.searchState(filter: "budget", currentMatch: 1), playback: playback, as: "library-search", scheme: scheme)
        }
    }

    /// The Library window with the notes the AI wrote for the selected meeting.
    @Test func renderNotesImages() throws {
        // The notes are longer than the window; with one topic fewer the picture ends inside the decisions, not on their heading.
        var notes = LibraryFixtures.notes
        notes.content.topics.removeLast()
        notes.content.decisions.removeLast()
        notes.content.actionItems.removeLast()
        var state = LibraryFixtures.state(tab: .notes, notes: .ready(notes, .available))
        // The fixture treats an empty search as one that matches everything; the picture shows no search.
        state.detail?.search = nil
        for scheme in [ColorScheme.light, .dark] {
            let playback = PlaybackState(sessionID: LibraryFixtures.planning.id, position: 0, duration: 2_520, paragraphs: LibraryFixtures.paragraphs)
            try renderLibrary(state, playback: playback, as: "notes", scheme: scheme)
        }
    }

    /// The Library window with the pictures taken during the selected meeting, each with the AI's description.
    @Test func renderScreenshotsImages() throws {
        LibraryFixtures.installDemoPictures()
        var state = LibraryFixtures.state(tab: .screenshots, screenshots: LibraryFixtures.screenshotsState())
        state.detail?.search = nil
        for scheme in [ColorScheme.light, .dark] {
            let playback = PlaybackState(sessionID: LibraryFixtures.planning.id, position: 0, duration: 2_520, paragraphs: LibraryFixtures.paragraphs)
            try renderLibrary(state, playback: playback, as: "screenshots", scheme: scheme)
        }
    }

    /// The Library window with a question asked of all meetings and its answer.
    @Test func renderAskImages() throws {
        let state = LibraryFixtures.askState(phase: LibraryFixtures.answer, question: "What did we decide about pricing?")
        for scheme in [ColorScheme.light, .dark] {
            let playback = PlaybackState(sessionID: LibraryFixtures.planning.id, position: 0, duration: 2_520, paragraphs: LibraryFixtures.paragraphs)
            try renderLibrary(state, playback: playback, as: "ask", scheme: scheme)
        }
    }

    private func renderLibrary(_ state: LibraryState, playback: PlaybackState, as name: String, scheme: ColorScheme) throws {
        let titleBar = 44.0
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
                if state.isAskShown {
                    AskView(ask: state.ask, actions: LibraryFixtures.noActions)
                } else if let detail = state.detail {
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
            library, to: outputDirectory, as: "\(name)-\(scheme == .dark ? "dark" : "light").png", scheme: scheme, language: "en",
            transparent: true, asActiveWindow: true)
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
