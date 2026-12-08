// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import SwiftUI
import Testing
@testable import LeanMemoUI

private let snapshotDirectory = ProcessInfo.processInfo.environment["LEANMEMO_UI_SNAPSHOTS"]

@MainActor
@Suite(.enabled(if: snapshotDirectory != nil)) struct SnapshotTests {
    private let noActions = PopoverActions(
        startNote: {}, recordLiveCall: {}, stop: {}, pause: {}, resume: {}, toggleMicrophoneMute: {}, turnOn: {}, turnOff: {},
        quit: {}, openRecordingsFolder: {}, openPrivacySettings: { _ in }, showSettings: {}, showFolderSetting: {}, dismiss: { _ in },
        showInFinder: { _ in }, rename: { _, _ in }, delete: { _ in }, checkForUpdates: {})
    private let bannerActions = BannerActions(skip: {}, recordNow: {}, neverRecord: {}, copyConsentLine: {}, close: {})
    private let indicatorActions = RecordingIndicatorActions(stop: {}, pause: {}, resume: {}, toggleMicrophoneMute: {})

    private let sessions = [
        SessionRowState(id: 3, title: "Zoom", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600 * 2), duration: nil),
        SessionRowState(id: 2, title: "Note", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600), duration: 305, isInterrupted: true),
        SessionRowState(id: 1, title: "Microsoft Teams", startedAt: Date(timeIntervalSince1970: 1_796_731_200), duration: 1_520),
    ]
    private let finishedSessions = [
        SessionRowState(id: 3, title: "Zoom", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600 * 2), duration: 2_710),
        SessionRowState(id: 2, title: "Note", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600), duration: 305, isInterrupted: true),
        SessionRowState(id: 1, title: "Microsoft Teams", startedAt: Date(timeIntervalSince1970: 1_796_731_200), duration: 1_520),
    ]
    private let artwork = testArtwork
    private let meter = LiveMeter(elapsed: 754, microphoneLevel: 0.35, systemLevel: 0.08)

    private func popoverCases() -> [(name: String, state: PopoverState)] {
        let shortcuts = PopoverState.Shortcuts(toggleNote: "⌃⌥N", pause: "⌃⌥P", muteMicrophone: "⌃⌥M")
        func state(
            _ status: PopoverState.Status, liveCall: String? = nil, attention: [AttentionItem] = [], sessions: [SessionRowState]? = nil,
            updates: UpdateStatus = UpdateStatus(canCheck: true)
        ) -> PopoverState {
            PopoverState(
                status: status, liveCall: liveCall, attention: attention, sessions: sessions ?? finishedSessions, shortcuts: shortcuts, updates: updates)
        }
        var cases: [(String, PopoverState)] = [
            ("idle", state(.idle(autoRecord: true))),
            ("idle-live-call", state(.idle(autoRecord: false), liveCall: "Zoom")),
            ("detected", state(.detected(app: "Zoom"))),
            ("recording", state(.recording(app: "Zoom", isMicrophoneMuted: false), sessions: sessions)),
            ("recording-note", state(.recording(app: nil, isMicrophoneMuted: false), sessions: sessions)),
            ("muted", state(.recording(app: "Zoom", isMicrophoneMuted: true), sessions: sessions)),
            ("paused", state(.paused, sessions: sessions)),
            ("disabled", state(.disabled)),
            ("empty", state(.idle(autoRecord: true), sessions: [])),
            ("update", state(.idle(autoRecord: true), updates: UpdateStatus(canCheck: true, availableVersion: "0.2.0"))),
            ("update-recording", state(.recording(app: "Zoom", isMicrophoneMuted: false), sessions: sessions, updates: UpdateStatus(canCheck: true, availableVersion: "0.2.0"))),
        ]
        let items: [(String, AttentionItem)] = [
            ("microphone", .microphonePermission), ("system-audio", .systemAudioSilent), ("failed", .recordingFailed),
            ("storage", .storageUnavailable), ("disk", .diskSpaceLow),
        ]
        cases += items.map { ("attention-\($0.0)", state(.idle(autoRecord: true), attention: [$0.1])) }
        cases.append(("attention-all", state(.idle(autoRecord: true), attention: [.microphonePermission, .systemAudioSilent, .recordingFailed, .storageUnavailable, .diskSpaceLow])))
        return cases
    }

    @Test func renderPopovers() throws {
        for (name, state) in popoverCases() {
            for scheme in [ColorScheme.light, .dark] {
                try render(PopoverView(state: state, actions: noActions, meter: meter), as: "popover-\(name)", scheme: scheme, language: "en")
            }
        }
        for name in ["recording", "muted", "update"] {
            let translated = try #require(popoverCases().first { $0.name == name })
            for language in ["fi", "es"] {
                for scheme in [ColorScheme.light, .dark] {
                    try render(PopoverView(state: translated.state, actions: noActions, meter: meter), as: "popover-\(name)", scheme: scheme, language: language)
                }
            }
        }
    }

    @Test func renderBanners() throws {
        let countdown = BannerViewState.countdown(app: "Microsoft Teams", deadline: .now.addingTimeInterval(3.5))
        let started = BannerViewState.recordingStarted(app: "Microsoft Teams")
        for (name, state) in [("banner-countdown", countdown), ("banner-started", started)] {
            for language in ["en", "fi", "es"] {
                for backdrop in Backdrop.allCases {
                    try render(
                        BannerView(state: state, actions: bannerActions, animatesAppearance: false), as: name, scheme: .dark, language: language,
                        backdrop: backdrop)
                }
            }
        }
    }

    @Test func renderIndicators() throws {
        for (name, state) in [("recording", RecordingIndicatorState.recording), ("muted", .muted), ("paused", .paused)] {
            for backdrop in Backdrop.allCases {
                try render(
                    RecordingIndicatorView(state: state, meter: meter, actions: indicatorActions), as: "indicator-\(name)", scheme: .dark,
                    language: "en", backdrop: backdrop)
            }
        }
    }

    @Test func renderLaunchNotice() throws {
        for (name, state) in [
            ("launch-notice", LaunchNoticeState(isEnabled: true, showsPointer: true, pointerOffset: 60)),
            ("launch-notice-off", LaunchNoticeState(isEnabled: false, showsPointer: true, pointerOffset: -40)),
            ("launch-notice-no-pointer", LaunchNoticeState(isEnabled: true, showsPointer: false)),
        ] {
            for language in ["en", "fi", "es"] {
                for backdrop in Backdrop.allCases {
                    try render(
                        LaunchNoticeView(state: state, dismiss: {}, animatesAppearance: false), as: name, scheme: .dark, language: language,
                        backdrop: backdrop)
                }
            }
        }
    }

    private let genericIcon = NSWorkspace.shared.icon(for: .applicationBundle)

    private func settingsCases() -> [(name: String, languages: [String], view: AnyView)] {
        let login = OpenAtLoginState(isOn: false)
        let general = GeneralPaneActions(
            setEnabled: { _ in }, setOpenAtLogin: { _ in }, setRecordingPill: { _ in }, setAutomaticUpdates: { _ in }, openLoginItemsSettings: {},
            appeared: {})
        let about = AboutPaneActions(openWebsite: {}, openSourceCode: {}, checkForUpdates: {}, showWhatsNew: {})
        let apps = MeetingCatalogSample.apps.enumerated().map { index, name in
            MeetingAppState(id: name, name: name, icon: genericIcon, isEnabled: index != 2 && index != 8)
        }
        let recordingActions = RecordingPaneActions(
            changeFolder: {}, showFolderInFinder: {}, setRetention: { _ in }, setConsentLanguage: { _ in }, setCustomConsentLine: { _ in },
            copyConsentLine: {})
        func recording(cloud: Bool, moving: Bool = false) -> RecordingPaneState {
            RecordingPaneState(
                folderPath: "/Users/anna/Library/Application Support/Lean Memo", isCloudSynced: cloud, canChangeFolder: !moving, isMoving: moving,
                retention: .days90, consentLanguage: .english, customConsentLine: "", effectiveConsentLine: ConsentLine.text(for: .english))
        }
        let shortcutActions = ShortcutsPaneActions(setHotkey: { _, _ in nil }, setRecording: { _ in }, restoreDefaults: {})
        var customized = Hotkey.defaults
        customized[.pause] = Hotkey(keyCode: 49, modifiers: [.control, .option, .command])
        return [
            ("general", ["en", "fi", "es"], AnyView(GeneralPane(
                state: GeneralPaneState(
                    isEnabled: true, openAtLogin: login, recordingPill: .automatic, updates: AutomaticUpdatesState(isAvailable: true, isOn: true)),
                actions: general))),
            ("general-approval", ["en"], AnyView(GeneralPane(
                state: GeneralPaneState(
                    isEnabled: true, openAtLogin: OpenAtLoginState(isOn: true, needsApproval: true), recordingPill: .always,
                    updates: AutomaticUpdatesState(isAvailable: true, isOn: false)),
                actions: general))),
            ("general-community", ["en", "fi", "es"], AnyView(GeneralPane(
                state: GeneralPaneState(
                    isEnabled: true, openAtLogin: login, recordingPill: .automatic, updates: AutomaticUpdatesState(isAvailable: false, isOn: false)),
                actions: general))),
            ("meetings", ["en", "fi", "es"], AnyView(MeetingsPane(
                state: MeetingsPaneState(autoRecord: true, apps: apps), actions: MeetingsPaneActions(setAutoRecord: { _ in }, setAppEnabled: { _, _ in })))),
            ("recording", ["en", "fi", "es"], AnyView(RecordingPane(state: recording(cloud: false), actions: recordingActions))),
            ("recording-cloud", ["en"], AnyView(RecordingPane(state: recording(cloud: true, moving: true), actions: recordingActions))),
            ("shortcuts", ["en", "fi", "es"], AnyView(ShortcutsPane(
                state: ShortcutsPaneState(bindings: customized), actions: shortcutActions))),
            ("shortcuts-conflict", ["en", "fi"], AnyView(ShortcutsPane(
                state: ShortcutsPaneState(bindings: Hotkey.defaults, unavailable: [.muteMic]), actions: shortcutActions,
                rejections: [.toggleNote: .conflict(.pause), .pause: .needsModifier]))),
            ("about", ["en", "fi", "es"], AnyView(AboutPane(
                state: AboutPaneState(version: "0.1.0", build: nil, acknowledgements: "Acknowledgements", canCheckForUpdates: true),
                actions: about))),
            ("about-community", ["en"], AnyView(AboutPane(
                state: AboutPaneState(version: "0.1.0", build: nil, acknowledgements: "Acknowledgements", canCheckForUpdates: false),
                actions: about))),
        ]
    }

    @Test func renderSettingsPanes() throws {
        for (name, languages, view) in settingsCases() {
            for language in languages {
                for scheme in [ColorScheme.light, .dark] {
                    try render(view, as: "settings-\(name)", scheme: scheme, language: language)
                }
            }
        }
    }

    @Test func renderWhatsNew() throws {
        let changelog = Changelog(markdown: """
            ## Unreleased

            - Not shipped.

            ## 0.2.0 - 2026-12-20

            - **Updates** arrive quietly: Lean Memo tells you in the menu-bar popover and never restarts while you record.
            - Pick the apps to watch in [Settings](https://leanmemo.com).
            - A fix for a recording that stopped after the Mac woke from sleep.

            ## 0.1.1 - 2026-12-12

            - Faster start-up.
            - The consent line can be copied from the recording indicator.

            ## 0.1.0 - 2026-12-08

            - Lean Memo notices a call in Zoom, Microsoft Teams, Slack, Webex, FaceTime or a browser and records it after a short countdown.
            - Recordings stay in a folder on your Mac that you choose.
            """)
        for language in ["en", "fi", "es"] {
            for scheme in [ColorScheme.light, .dark] {
                try render(WhatsNewView(changelog: changelog, current: AppVersion("0.2.0")), as: "whats-new", scheme: scheme, language: language)
            }
        }
        try render(WhatsNewView(changelog: Changelog(markdown: ""), current: AppVersion("0.1.0")), as: "whats-new-empty", scheme: .light, language: "en")
    }

    private enum Backdrop: String, CaseIterable {
        case light, dark

        var color: Color { self == .light ? Color(red: 0xE9 / 255, green: 0xE9 / 255, blue: 0xEC / 255) : Color(red: 0x1E / 255, green: 0x1E / 255, blue: 0x22 / 255) }
    }

    private func render(_ view: some View, as name: String, scheme: ColorScheme, language: String, backdrop: Backdrop? = nil) throws {
        let directory = try #require(snapshotDirectory)
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let content = view
            .background(backdrop?.color ?? Color(nsColor: .windowBackgroundColor))
            .environment(\.brandArtwork, artwork)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.timeZone, .gmt)
            .environment(\.colorScheme, scheme)
        let hosting = NSHostingView(rootView: content)
        hosting.appearance = appearance
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: hosting.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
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
        let variant = backdrop.map { "on-\($0.rawValue)" } ?? (scheme == .dark ? "dark" : "light")
        try png.write(to: folder.appending(path: "\(name)-\(variant)-\(language).png"))
    }
}

private enum MeetingCatalogSample {
    static let apps = MeetingAppCatalog.standard.apps.map(\.displayName)
}
