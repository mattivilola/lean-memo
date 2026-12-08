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
        showInFinder: { _ in }, rename: { _, _ in }, delete: { _ in }, retryTranscript: { _ in },
        showTranscriptionSettings: {}, dismissSpeechModelPrompt: {})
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
    private let transcriptSessions = [
        SessionRowState(id: 4, title: "Zoom", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600 * 3), duration: 2_710, transcript: .transcribing(percent: 42)),
        SessionRowState(id: 3, title: "Microsoft Teams", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600 * 2), duration: 1_520, transcript: .waiting),
        SessionRowState(id: 2, title: "Note", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600), duration: 305, isInterrupted: true, transcript: .failed),
        SessionRowState(id: 1, title: "Google Meet", startedAt: Date(timeIntervalSince1970: 1_796_731_200), duration: 1_520, transcript: .failed),
    ]
    private let waitingSessions = [
        SessionRowState(id: 2, title: "Zoom", startedAt: Date(timeIntervalSince1970: 1_796_731_200 + 3_600), duration: 2_710, transcript: .waiting),
        SessionRowState(id: 1, title: "Microsoft Teams", startedAt: Date(timeIntervalSince1970: 1_796_731_200), duration: 1_520, transcript: .waiting),
    ]
    private let artwork = testArtwork
    private let meter = LiveMeter(elapsed: 754, microphoneLevel: 0.35, systemLevel: 0.08)

    private func popoverCases() -> [(name: String, state: PopoverState)] {
        let shortcuts = PopoverState.Shortcuts(toggleNote: "⌃⌥N", pause: "⌃⌥P", muteMicrophone: "⌃⌥M")
        func state(
            _ status: PopoverState.Status, liveCall: String? = nil, attention: [AttentionItem] = [], sessions: [SessionRowState]? = nil,
            needsSpeechModel: Bool = false
        ) -> PopoverState {
            PopoverState(
                status: status, liveCall: liveCall, attention: attention, sessions: sessions ?? finishedSessions, shortcuts: shortcuts,
                needsSpeechModel: needsSpeechModel)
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
            ("transcripts", state(.idle(autoRecord: true), sessions: transcriptSessions)),
            ("speech-model", state(.idle(autoRecord: true), sessions: waitingSessions, needsSpeechModel: true)),
            ("speech-model-attention", state(.idle(autoRecord: true), attention: [.diskSpaceLow], sessions: waitingSessions, needsSpeechModel: true)),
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
        for name in ["recording", "muted", "transcripts", "speech-model"] {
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
            setEnabled: { _ in }, setOpenAtLogin: { _ in }, setRecordingPill: { _ in }, openLoginItemsSettings: {}, appeared: {})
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
        let transcriptionActions = TranscriptionPaneActions(
            download: {}, cancelDownload: {}, deleteModel: {}, setLanguage: { _ in }, setVocabulary: { _ in })
        func transcription(
            _ model: SpeechModelInstaller.Status, failure: SpeechModelInstaller.Failure? = nil, language: TranscriptionLanguage = .auto,
            vocabulary: String = "", activity: TranscriptionPaneState.Activity? = nil
        ) -> TranscriptionPaneState {
            TranscriptionPaneState(
                modelName: "Whisper large-v3 turbo", modelBytes: 875_073_173, model: model, failure: failure, language: language,
                vocabulary: vocabulary, activity: activity)
        }
        let terms = "Leanmemo, Aaltobusiness, Matti Vilola, ILO Applications"
        let shortcutActions = ShortcutsPaneActions(setHotkey: { _, _ in nil }, setRecording: { _ in }, restoreDefaults: {})
        var customized = Hotkey.defaults
        customized[.pause] = Hotkey(keyCode: 49, modifiers: [.control, .option, .command])
        return [
            ("general", ["en", "fi", "es"], AnyView(GeneralPane(
                state: GeneralPaneState(isEnabled: true, openAtLogin: login, recordingPill: .automatic), actions: general))),
            ("general-approval", ["en"], AnyView(GeneralPane(
                state: GeneralPaneState(isEnabled: true, openAtLogin: OpenAtLoginState(isOn: true, needsApproval: true), recordingPill: .always),
                actions: general))),
            ("meetings", ["en", "fi", "es"], AnyView(MeetingsPane(
                state: MeetingsPaneState(autoRecord: true, apps: apps), actions: MeetingsPaneActions(setAutoRecord: { _ in }, setAppEnabled: { _, _ in })))),
            ("recording", ["en", "fi", "es"], AnyView(RecordingPane(state: recording(cloud: false), actions: recordingActions))),
            ("recording-cloud", ["en"], AnyView(RecordingPane(state: recording(cloud: true, moving: true), actions: recordingActions))),
            ("transcription-not-downloaded", ["en", "fi", "es"], AnyView(TranscriptionPane(
                state: transcription(.notInstalled, activity: .waitingForModel(count: 3)), actions: transcriptionActions))),
            ("transcription-downloading", ["en", "fi", "es"], AnyView(TranscriptionPane(
                state: transcription(.downloading(bytes: 312_000_000)), actions: transcriptionActions))),
            ("transcription-paused", ["en"], AnyView(TranscriptionPane(
                state: transcription(.partial(bytes: 180_000_000), failure: .noConnection), actions: transcriptionActions))),
            ("transcription-installed", ["en", "fi", "es"], AnyView(TranscriptionPane(
                state: transcription(.installed, language: .finnish, vocabulary: terms, activity: .transcribing(position: 1, total: 3, percent: 42)),
                actions: transcriptionActions))),
            ("transcription-installed-idle", ["en"], AnyView(TranscriptionPane(
                state: transcription(.installed), actions: transcriptionActions))),
            ("transcription-errors", ["en", "fi", "es"], AnyView(TranscriptionPane(
                state: transcription(.notInstalled, failure: .notEnoughSpace(neededBytes: 1_075_073_173), activity: .waitingForModel(count: 1)),
                actions: transcriptionActions))),
            ("transcription-checksum", ["en"], AnyView(TranscriptionPane(
                state: transcription(.notInstalled, failure: .checksum), actions: transcriptionActions))),
            ("transcription-recording", ["en", "fi", "es"], AnyView(TranscriptionPane(
                state: transcription(.installed, activity: .pausedWhileRecording), actions: transcriptionActions))),
            ("transcription-low-power", ["en"], AnyView(TranscriptionPane(
                state: transcription(.installed, activity: .pausedInLowPowerMode), actions: transcriptionActions))),
            ("shortcuts", ["en", "fi", "es"], AnyView(ShortcutsPane(
                state: ShortcutsPaneState(bindings: customized), actions: shortcutActions))),
            ("shortcuts-conflict", ["en", "fi"], AnyView(ShortcutsPane(
                state: ShortcutsPaneState(bindings: Hotkey.defaults, unavailable: [.muteMic]), actions: shortcutActions,
                rejections: [.toggleNote: .conflict(.pause), .pause: .needsModifier]))),
            ("about", ["en", "fi", "es"], AnyView(AboutPane(
                state: AboutPaneState(version: "0.1.0", build: nil, acknowledgements: "Acknowledgements"),
                actions: AboutPaneActions(openWebsite: {}, openSourceCode: {})))),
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
