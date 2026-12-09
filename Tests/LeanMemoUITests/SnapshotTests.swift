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
        quit: {}, openRecordingsFolder: {}, openPrivacySettings: { _ in }, showSettings: {}, showFolderSetting: {},
        showStorageSetting: {}, dismiss: { _ in },
        showInFinder: { _ in }, rename: { _, _ in }, delete: { _ in }, buyLicense: {}, showLicenseSettings: {}, takeScreenshot: {},
        retryTranscript: { _ in }, showTranscriptionSettings: {}, dismissSpeechModelPrompt: {},
        showLibrary: {}, showSession: { _ in }, checkForUpdates: {}, toggleAutomaticScreenshots: {})
    private let bannerActions = BannerActions(skip: {}, recordNow: {}, neverRecord: {}, copyConsentLine: {}, close: {})
    private let indicatorActions = RecordingIndicatorActions(
        stop: {}, pause: {}, resume: {}, toggleMicrophoneMute: {}, takeScreenshot: {},
        toggleAutomaticScreenshots: {})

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
        let shortcuts = PopoverState.Shortcuts(toggleNote: "⌃⌥N", pause: "⌃⌥P", muteMicrophone: "⌃⌥M", screenshot: "⌃⌥S")
        func state(
            _ status: PopoverState.Status, liveCall: String? = nil, callEnded: Bool = false, attention: [AttentionItem] = [],
            sessions: [SessionRowState]? = nil, needsSpeechModel: Bool = false, updates: UpdateStatus = UpdateStatus(canCheck: true),
            automaticScreenshots: AutomaticScreenshotsStatus = .off
        ) -> PopoverState {
            PopoverState(
                status: status, liveCall: liveCall, callEnded: callEnded, attention: attention, sessions: sessions ?? finishedSessions, shortcuts: shortcuts,
                needsSpeechModel: needsSpeechModel, updates: updates, automaticScreenshots: automaticScreenshots)
        }
        var cases: [(String, PopoverState)] = [
            ("idle", state(.idle(autoRecord: true))),
            ("idle-live-call", state(.idle(autoRecord: false), liveCall: "Zoom")),
            ("detected", state(.detected(app: "Zoom"))),
            ("recording", state(.recording(app: "Zoom", isMicrophoneMuted: false), sessions: sessions)),
            ("call-ended", state(.recording(app: "Zoom", isMicrophoneMuted: false), callEnded: true, sessions: sessions)),
            ("recording-note", state(.recording(app: nil, isMicrophoneMuted: false), sessions: sessions)),
            ("recording-screenshots", state(.recording(app: "Zoom", isMicrophoneMuted: false), sessions: sessions, automaticScreenshots: .on)),
            (
                "recording-screenshots-hold",
                state(.recording(app: "Zoom", isMicrophoneMuted: false), sessions: sessions, automaticScreenshots: .onHold)
            ),
            ("muted-screenshots", state(.recording(app: "Zoom", isMicrophoneMuted: true), sessions: sessions, automaticScreenshots: .on)),
            ("paused-screenshots", state(.paused, sessions: sessions, automaticScreenshots: .on)),
            ("muted", state(.recording(app: "Zoom", isMicrophoneMuted: true), sessions: sessions)),
            ("paused", state(.paused, sessions: sessions)),
            ("disabled", state(.disabled)),
            ("empty", state(.idle(autoRecord: true), sessions: [])),
            ("unlicensed", state(.unlicensed)),
            ("transcripts", state(.idle(autoRecord: true), sessions: transcriptSessions)),
            ("speech-model", state(.idle(autoRecord: true), sessions: waitingSessions, needsSpeechModel: true)),
            ("speech-model-attention", state(.idle(autoRecord: true), attention: [.diskSpaceLow], sessions: waitingSessions, needsSpeechModel: true)),
            ("update", state(.idle(autoRecord: true), updates: UpdateStatus(canCheck: true, availableVersion: "0.2.0"))),
            ("update-recording", state(.recording(app: "Zoom", isMicrophoneMuted: false), sessions: sessions, updates: UpdateStatus(canCheck: true, availableVersion: "0.2.0"))),
        ]
        let items: [(String, AttentionItem)] = [
            ("microphone", .microphonePermission), ("system-audio", .systemAudioSilent), ("failed", .recordingFailed),
            ("storage", .storageUnavailable), ("disk", .diskSpaceLow), ("screen-recording", .screenRecordingPermission),
        ]
        cases += items.map { ("attention-\($0.0)", state(.idle(autoRecord: true), attention: [$0.1])) }
        cases.append(("attention-all", state(.idle(autoRecord: true), attention: AttentionItem.allCases)))
        return cases
    }

    @Test func renderPopovers() throws {
        for (name, state) in popoverCases() {
            for scheme in [ColorScheme.light, .dark] {
                try render(PopoverView(state: state, actions: noActions, meter: meter), as: "popover-\(name)", scheme: scheme, language: "en")
            }
        }
        for name in ["recording", "muted", "unlicensed", "transcripts", "speech-model", "update", "recording-screenshots", "call-ended"] {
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
        for (name, state, screenshots) in [
            ("recording", RecordingIndicatorState.recording, AutomaticScreenshotsStatus.off), ("muted", .muted, .off), ("paused", .paused, .off),
            ("recording-screenshots", .recording, .on), ("muted-screenshots", .muted, .on), ("paused-screenshots", .paused, .on),
            ("recording-screenshots-hold", .recording, .onHold), ("muted-screenshots-hold", .muted, .onHold),
        ] {
            for language in name.hasSuffix("screenshots") ? ["en", "fi", "es"] : ["en"] {
                for backdrop in Backdrop.allCases {
                    try render(
                        RecordingIndicatorView(state: state, meter: meter, actions: indicatorActions, automaticScreenshots: screenshots),
                        as: "indicator-\(name)", scheme: .dark, language: language, backdrop: backdrop)
                }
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

    private let noticeActions = ScreenshotNoticeActions(
        showInFinder: {}, delete: {}, openSystemSettings: {}, hoverChanged: { _ in }, dismiss: {})

    @Test func renderScreenshotNotice() throws {
        let slide = try #require(testSlide)
        for (name, state) in [
            ("screenshot-notice-recording", ScreenshotNoticeState(kind: .saved, thumbnail: slide, sessionTitle: "Microsoft Teams")),
            ("screenshot-notice-note", ScreenshotNoticeState(kind: .saved, thumbnail: slide, sessionTitle: "Note")),
            ("screenshot-notice-not-recording", ScreenshotNoticeState(kind: .saved, thumbnail: slide)),
            ("screenshot-notice-paused", ScreenshotNoticeState(kind: .paused)),
            ("screenshot-notice-permission", ScreenshotNoticeState(kind: .permissionNeeded)),
            ("screenshot-notice-failed", ScreenshotNoticeState(kind: .failed)),
        ] {
            for language in ["en", "fi", "es"] {
                for backdrop in Backdrop.allCases {
                    try render(
                        ScreenshotNoticeView(state: state, actions: noticeActions, animatesAppearance: false), as: name, scheme: .dark,
                        language: language, backdrop: backdrop)
                }
            }
        }
    }

    private let genericIcon = NSWorkspace.shared.icon(for: .applicationBundle)

    private func settingsCases() throws -> [(name: String, languages: [String], view: AnyView)] {
        let login = OpenAtLoginState(isOn: false)
        let general = GeneralPaneActions(
            setEnabled: { _ in }, setOpenAtLogin: { _ in }, setRecordingPill: { _ in }, setAutomaticUpdates: { _ in }, openLoginItemsSettings: {},
            showWelcomeGuide: {}, appeared: {})
        let about = AboutPaneActions(openWebsite: {}, openSourceCode: {}, checkForUpdates: {}, showWhatsNew: {})
        let apps = MeetingCatalogSample.apps.enumerated().map { index, name in
            MeetingAppState(id: name, name: name, icon: genericIcon, isEnabled: index != 2 && index != 8)
        }
        let recordingActions = RecordingPaneActions(
            changeFolder: {}, showFolderInFinder: {}, setConsentLanguage: { _ in }, setCustomConsentLine: { _ in },
            copyConsentLine: {}, setScreenshotAtStart: { _ in }, setScreenshotInterval: { _ in }, setScreenshotOnChange: { _ in },
            setSaveLocation: { _ in }, openLocationSettings: {})
        func recording(
            cloud: Bool, moving: Bool = false, screenshots: Bool = false, location: PermissionSwitchState? = nil, aiHost: String? = nil
        ) -> RecordingPaneState {
            RecordingPaneState(
                folderPath: "/Users/anna/Library/Application Support/Lean Memo", isCloudSynced: cloud, canChangeFolder: !moving, isMoving: moving,
                consentLanguage: .english, customConsentLine: "", effectiveConsentLine: ConsentLine.text(for: .english),
                screenshotAtStart: screenshots, screenshotInterval: screenshots ? .minutes5 : .off, screenshotOnChange: screenshots,
                saveLocation: location ?? PermissionSwitchState(isOn: false, permission: .notAsked), aiScreenshotHost: aiHost)
        }
        let meetingsActions = MeetingsPaneActions(
            setAutoRecord: { _ in }, setAppEnabled: { _, _ in }, setUseCalendar: { _ in }, openCalendarSettings: {})
        func meetings(_ calendar: PermissionSwitchState) -> AnyView {
            AnyView(MeetingsPane(state: MeetingsPaneState(autoRecord: true, apps: apps, useCalendar: calendar), actions: meetingsActions))
        }
        let storageActions = StoragePaneActions(appeared: {}, disappeared: {}, setAge: { _ in }, cleanUp: { _ in }, setRetention: { _ in })
        let typical = StoragePaneState(
            usage: StorageSample.usage(), isMeasuring: false, retention: .days90, age: .days90, preview: StorageSample.preview)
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
        return try licenseCases() + privacyCases() + [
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
            ("meetings", ["en", "fi", "es"], meetings(PermissionSwitchState(isOn: false, permission: .notAsked))),
            ("meetings-calendar-on", ["en", "fi", "es"], meetings(PermissionSwitchState(isOn: true, permission: .allowed))),
            ("meetings-calendar-refused", ["en", "fi", "es"], meetings(PermissionSwitchState(isOn: true, permission: .denied))),
            ("recording", ["en", "fi", "es"], AnyView(RecordingPane(state: recording(cloud: false), actions: recordingActions))),
            ("recording-cloud", ["en"], AnyView(RecordingPane(state: recording(cloud: true, moving: true), actions: recordingActions))),
            ("recording-automatic", ["en", "fi", "es"], AnyView(RecordingPane(
                state: recording(cloud: false, screenshots: true, location: PermissionSwitchState(isOn: true, permission: .allowed)),
                actions: recordingActions))),
            ("recording-ai", ["en", "fi", "es"], AnyView(RecordingPane(
                state: recording(cloud: false, screenshots: true, location: PermissionSwitchState(isOn: true, permission: .allowed), aiHost: "api.openai.com"),
                actions: recordingActions))),
            ("recording-location-refused", ["en", "fi", "es"], AnyView(RecordingPane(
                state: recording(cloud: false, location: PermissionSwitchState(isOn: true, permission: .denied)), actions: recordingActions))),
            ("storage", ["en", "fi", "es"], AnyView(StoragePane(state: typical, actions: storageActions))),
            ("storage-low-disk", ["en"], AnyView(StoragePane(
                state: StoragePaneState(
                    usage: StorageSample.usage(free: 1_400_000_000), isMeasuring: false, retention: .forever, age: .days30, preview: StorageSample.preview),
                actions: storageActions))),
            ("storage-empty", ["en"], AnyView(StoragePane(
                state: StoragePaneState(
                    usage: StorageSample.usage(audio: 0, screenshots: 0, database: 0, other: 0), isMeasuring: false, retention: .days30, age: .days30,
                    preview: CleanUp.Preview(count: 0, audioBytes: 0, screenshotBytes: 0)),
                actions: storageActions))),
            ("storage-measuring", ["en"], AnyView(StoragePane(
                state: StoragePaneState(usage: nil, isMeasuring: true, retention: .days90, age: .days90, preview: nil), actions: storageActions))),
            ("storage-result", ["en"], AnyView(StoragePane(
                state: StoragePaneState(
                    usage: StorageSample.usage(), isMeasuring: true, retention: .days90, age: .days90,
                    preview: CleanUp.Preview(count: 1, audioBytes: 40_000_000, screenshotBytes: 0),
                    outcome: CleanUp.Outcome(cleaned: 11, failed: 2, freedBytes: 1_182_000_000)),
                actions: storageActions))),
            ("storage-confirm", ["en", "fi", "es"], AnyView(CleanUpConfirmation(count: 12, cancel: {}, confirm: { _ in }))),
            ("storage-confirm-one", ["en"], AnyView(CleanUpConfirmation(count: 1, cancel: {}, confirm: { _ in }))),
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
                state: AboutPaneState(version: "0.1.0", build: nil, acknowledgements: "Acknowledgements", canCheckForUpdates: true),
                actions: about))),
            ("about-community", ["en"], AnyView(AboutPane(
                state: AboutPaneState(version: "0.1.0", build: nil, acknowledgements: "Acknowledgements", canCheckForUpdates: false),
                actions: about))),
        ]
    }

    private func licenseCases() -> [(name: String, languages: [String], view: AnyView)] {
        let actions = LicensePaneActions(
            activate: { _ in }, buy: {}, openLicenseFile: {}, check: {}, manageDevices: {}, buyOfficialBuild: {}, appeared: {})
        let activatedAt = Date(timeIntervalSince1970: 1_796_731_200)
        func pane(_ state: LicensePaneState, key: String = "") -> AnyView {
            AnyView(LicensePane(state: state, actions: actions, key: key))
        }
        let failures: [(String, LicensePaneState.Failure)] = [
            ("key-not-found", .keyNotFound), ("refused", .activationRefused), ("offline", .offline), ("unexpected", .unexpected(status: 500)),
            ("invalid-file", .invalidFile), ("not-saved", .notSaved),
        ]
        let key = LicensePaneState.Form.key(maskedKey: "LMEMO-…C3D4", activatedAt: activatedAt)
        return [
            ("license-unlicensed", ["en", "fi", "es"], pane(LicensePaneState(form: .unlicensed))),
            ("license-unlicensed-typed", ["en"], pane(LicensePaneState(form: .unlicensed), key: "LMEMO-8F2A-91C0-77D1-C3D4")),
            ("license-busy", ["en"], pane(LicensePaneState(form: .unlicensed, isBusy: true), key: "LMEMO-8F2A-91C0-77D1-C3D4")),
            ("license-revoked", ["en"], pane(LicensePaneState(form: .unlicensed, message: .revoked))),
            ("license-key", ["en", "fi", "es"], pane(LicensePaneState(form: key))),
            ("license-key-activated", ["en"], pane(LicensePaneState(form: key, message: .activated))),
            ("license-key-checking", ["en"], pane(LicensePaneState(form: key, isBusy: true))),
            ("license-key-valid", ["en"], pane(LicensePaneState(form: key, message: .stillValid))),
            ("license-key-offline", ["en"], pane(LicensePaneState(form: key, message: .failed(.offline)))),
            ("license-file", ["en", "fi", "es"], pane(LicensePaneState(form: .file(licenseID: "LM-2026-0042", email: "anna@example.com")))),
            ("license-community", ["en", "fi", "es"], pane(LicensePaneState(form: .community))),
        ] + failures.map { name, failure in
            ("license-\(name)", ["en"], pane(LicensePaneState(form: .unlicensed, message: .failed(failure)), key: "LMEMO-8F2A-91C0"))
        }
    }

    private func aiCases() -> [(name: String, languages: [String], view: AnyView)] {
        let actions = AIPaneActions(
            select: { _ in }, connect: { _, _, _, _ in }, confirmConsent: {}, cancelConsent: {}, disconnect: {}, setNotesAutomatic: { _ in },
            chooseTool: { _ in }, installTool: { _ in }, copyCommand: { _ in }, appeared: {})
        func pane(_ state: AIPaneState) -> AnyView { AnyView(AIPane(state: state, actions: actions)) }
        let models = ["gpt-6-luna", "gpt-6-luna-mini", "gpt-6-terra"]
        let connected = AIPaneState(isConnected: true, hasSavedKey: true, models: models, status: .connected(host: "api.openai.com"))
        return [
            ("ai-not-connected", ["en", "fi", "es"], pane(AIPaneState())),
            ("ai-connecting", ["en"], pane(AIPaneState(status: .connecting))),
            ("ai-connected", ["en", "fi", "es"], pane(connected)),
            ("ai-connected-local", ["en"], pane(AIPaneState(
                address: "http://localhost:11434/v1", model: "llama-4-8b", isConnected: true, models: ["llama-4-8b"], notesAutomatic: false,
                status: .connected(host: "localhost")))),
            ("ai-error-key", ["en", "fi", "es"], pane(AIPaneState(status: .failed(.unauthorized)))),
            ("ai-error-model", ["en"], pane(AIPaneState(models: models, status: .failed(.modelNotListed("gpt-6-sol"))))),
            ("ai-error-offline", ["en"], pane(AIPaneState(status: .failed(.offline)))),
            ("ai-error-address", ["en"], pane(AIPaneState(address: "http://example.com", status: .failed(.invalidAddress)))),
            ("ai-error-key-not-saved", ["en"], pane(AIPaneState(status: .failed(.keyNotSaved)))),
        ] + AIProviderKind.allCases.filter(\.isSubscription).flatMap { toolCases($0, pane: pane) }
    }

    /// The pane of a subscription in each state of its program, sign-in and connection.
    private func toolCases(
        _ kind: AIProviderKind, pane: @escaping (AIPaneState) -> AnyView
    ) -> [(name: String, languages: [String], view: AnyView)] {
        let name = kind.rawValue
        let everywhere = ["en", "fi", "es"]
        let signedIn: ToolSignIn = .signedIn(kind == .codex ? "Logged in using ChatGPT" : nil)
        let version = kind == .codex ? "codex-cli 0.174.0" : "1.5.26"
        let ready = AIPaneState.Tool.found(path: "~/.local/bin/\(kind.command)", version: version, signIn: signedIn)
        func state(
            tool: AIPaneState.Tool = ready, model: String = "", isConnected: Bool = false, status: AIPaneState.Status = .notConnected
        ) -> AIPaneState {
            AIPaneState(provider: kind, model: model, isConnected: isConnected, status: status, tool: tool)
        }
        return [
            ("ai-\(name)-checking", ["en"], pane(state(tool: .checking))),
            ("ai-\(name)-not-found", everywhere, pane(state(tool: .notFound))),
            ("ai-\(name)-not-found-failed", ["en"], pane(state(tool: .notFound, status: .failed(.toolNotFound(kind))))),
            ("ai-\(name)-not-signed-in", everywhere, pane(state(tool: .found(path: "~/.local/bin/\(kind.command)", version: version, signIn: .notSignedIn)))),
            ("ai-\(name)-not-signed-in-failed", ["en"], pane(state(
                tool: .found(path: "~/.local/bin/\(kind.command)", version: version, signIn: .notSignedIn), status: .failed(.notSignedIn(kind))))),
            ("ai-\(name)-ready", everywhere, pane(state())),
            ("ai-\(name)-ready-long-path", ["en"], pane(state(
                tool: .found(path: "~/.nvm/versions/node/v22.11.0/bin/\(kind.command)", version: version, signIn: signedIn), model: "a-model-with-a-long-name-4.1-pro"))),
            ("ai-\(name)-connecting", ["en"], pane(state(status: .connecting))),
            ("ai-\(name)-connected", everywhere, pane(state(isConnected: true, status: .connected(host: kind.sourceHost)))),
            ("ai-\(name)-connected-model", ["en"], pane(state(
                model: "a-model-4.1", isConnected: true, status: .connected(host: kind.sourceHost)))),
            ("ai-\(name)-error-limit", ["en"], pane(state(isConnected: true, status: .failed(.rateLimited)))),
            ("ai-\(name)-error-unexpected", ["en"], pane(state(status: .failed(.toolFailed(kind, message: "The model is not available."))))),
        ]
    }

    @Test func renderConsentSheet() throws {
        for language in ["en", "fi", "es"] {
            for scheme in [ColorScheme.light, .dark] {
                try render(AIConsentSheet(host: "api.openai.com", cancel: {}, confirm: {}), as: "settings-ai-consent", scheme: scheme, language: language)
                for kind in AIProviderKind.allCases.filter(\.isSubscription) {
                    try render(
                        AIToolConsentSheet(kind: kind, cancel: {}, confirm: {}), as: "settings-ai-consent-\(kind.rawValue)", scheme: scheme, language: language)
                }
            }
        }
    }

    private func privacyCases() throws -> [(name: String, languages: [String], view: AnyView)] {
        let actions = PrivacyPaneActions(
            openMicrophoneSettings: {}, openSystemAudioSettings: {}, openLocationSettings: {}, openCalendarSettings: {}, appeared: {})
        let cloud = try #require(AIEndpoint(address: "https://api.openai.com/v1"))
        let local = try #require(AIEndpoint(address: "http://localhost:11434/v1"))
        let off = PermissionSwitchState(isOn: false, permission: .notAsked)
        func pane(
            microphone: PermissionStatus, flavor: BuildFlavor, ai: AIEndpoint? = nil, tool: AIProviderKind? = nil, location: PermissionSwitchState = off,
            calendar: PermissionSwitchState = off
        ) -> AnyView {
            AnyView(PrivacyPane(
                state: PrivacyPaneState(
                    microphone: microphone, systemAudio: .unknown, folderPath: "/Users/anna/Library/Application Support/Lean Memo",
                    flavor: flavor, aiEndpoint: ai, aiTool: tool, location: location, calendar: calendar),
                actions: actions))
        }
        return [
            ("privacy-ai", ["en", "fi", "es"], pane(microphone: .allowed, flavor: .official, ai: cloud)),
            ("privacy-ai-community", ["en"], pane(microphone: .allowed, flavor: .community, ai: cloud)),
            ("privacy-ai-local", ["en", "fi", "es"], pane(microphone: .allowed, flavor: .community, ai: local)),
            ("privacy-ai-codex", ["en", "fi", "es"], pane(microphone: .allowed, flavor: .official, tool: .codex)),
            ("privacy-ai-antigravity", ["en", "fi", "es"], pane(microphone: .allowed, flavor: .community, tool: .antigravity)),
            ("privacy", ["en", "fi", "es"], pane(microphone: .allowed, flavor: .official)),
            ("privacy-denied", ["en"], pane(microphone: .denied, flavor: .official)),
            ("privacy-not-asked", ["en"], pane(microphone: .notAsked, flavor: .official)),
            ("privacy-context", ["en", "fi", "es"], pane(
                microphone: .allowed, flavor: .official, location: PermissionSwitchState(isOn: true, permission: .allowed),
                calendar: PermissionSwitchState(isOn: true, permission: .allowed))),
            ("privacy-context-refused", ["en"], pane(
                microphone: .allowed, flavor: .community, location: PermissionSwitchState(isOn: true, permission: .denied),
                calendar: PermissionSwitchState(isOn: true, permission: .denied))),
            ("privacy-community", ["en", "fi", "es"], pane(microphone: .allowed, flavor: .community)),
        ]
    }

    @Test func renderSettingsPanes() throws {
        for (name, languages, view) in try settingsCases() + aiCases() {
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

    // MARK: Welcome guide

    @Test func renderWelcomeGuide() throws {
        func render(_ step: WelcomeStep, _ state: WelcomeGuideState? = nil, as name: String? = nil, scheme: ColorScheme, language: String) throws {
            let state = state ?? WelcomeSample.state(step)
            try self.render(
                WelcomeGuideView(state: state, actions: WelcomeSample.actions).environment(\.holdsIllustrationsStill, true),
                as: "welcome-\(name ?? step.rawValue)", scheme: scheme, language: language)
        }
        for step in WelcomeStep.allCases {
            for scheme in [ColorScheme.light, .dark] { try render(step, scheme: scheme, language: "en") }
            for language in ["fi", "es"] { try render(step, scheme: .light, language: language) }
        }
        var permissions = WelcomePermissionsState(microphone: .notAsked, systemAudio: .notAsked, screenRecording: .denied)
        try render(.permissions, WelcomeSample.state(.permissions, permissions), as: "permissions-not-asked", scheme: .light, language: "en")
        permissions = WelcomePermissionsState(microphone: .allowed, systemAudio: .asking, screenRecording: .denied)
        try render(.permissions, WelcomeSample.state(.permissions, permissions), as: "permissions-asking", scheme: .light, language: "en")
        permissions = WelcomePermissionsState(microphone: .allowed, systemAudio: .asked, screenRecording: .allowed)
        for scheme in [ColorScheme.light, .dark] {
            try render(.permissions, WelcomeSample.state(.permissions, permissions), as: "permissions-allowed", scheme: scheme, language: "en")
        }
        permissions = WelcomePermissionsState(microphone: .allowed, systemAudio: .unavailable, screenRecording: .denied)
        try render(.permissions, WelcomeSample.state(.permissions, permissions), as: "permissions-unavailable", scheme: .light, language: "en")
        permissions = WelcomePermissionsState(microphone: .denied, systemAudio: .notAsked, screenRecording: .denied)
        for scheme in [ColorScheme.light, .dark] {
            try render(.permissions, WelcomeSample.state(.permissions, permissions), as: "permissions-denied", scheme: scheme, language: "en")
        }

        var state = WelcomeSample.state(.model)
        state.model.model = .downloading(bytes: 312_000_000)
        try render(.model, state, as: "model-downloading", scheme: .light, language: "en")
        state.model.model = .partial(bytes: 180_000_000)
        state.model.failure = .noConnection
        try render(.model, state, as: "model-paused", scheme: .light, language: "en")
        state.model.model = .installed
        state.model.failure = nil
        for scheme in [ColorScheme.light, .dark] { try render(.model, state, as: "model-installed", scheme: scheme, language: "en") }

        state = WelcomeSample.state(.folder)
        state.folder.fileVault = .off
        state.folder.isCloudSynced = true
        try render(.folder, state, as: "folder-filevault-off", scheme: .light, language: "en")
        state.folder.fileVault = .unknown
        state.folder.isCloudSynced = false
        try render(.folder, state, as: "folder-filevault-unknown", scheme: .light, language: "en")

        state = WelcomeSample.state(.finishing)
        state.openAtLogin = OpenAtLoginState(isOn: true, needsApproval: true)
        state.shortcuts[2].display = nil
        try render(.finishing, state, as: "finishing-approval", scheme: .light, language: "en")

        state = WelcomeSample.state(.license)
        state.license = LicensePaneState(form: .unlicensed, message: .failed(.offline))
        try render(.license, state, as: "license-error", scheme: .light, language: "en")
        state.license = LicensePaneState(form: .key(maskedKey: "LMEMO-…C3D4", activatedAt: Date(timeIntervalSince1970: 1_796_731_200)), message: .activated)
        try render(.license, state, as: "license-activated", scheme: .light, language: "en")
        state = WelcomeSample.state(.ready)
        state.shortcuts[0].display = nil
        try render(.ready, state, as: "ready-no-shortcut", scheme: .light, language: "en")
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

private enum StorageSample {
    static let preview = CleanUp.Preview(count: 12, audioBytes: 986_000_000, screenshotBytes: 210_000_000)

    static func usage(
        audio: Int64 = 1_240_000_000, screenshots: Int64 = 342_000_000, database: Int64 = 18_500_000, other: Int64 = 28_000,
        free: Int64 = 187_400_000_000
    ) -> StorageUsage {
        StorageUsage(
            audioBytes: audio, screenshotBytes: screenshots, databaseBytes: database, otherBytes: other, volumeFreeBytes: free,
            volumeTotalBytes: 494_400_000_000, volumeName: "Macintosh HD")
    }
}

/// Invented but typical state for the welcome guide's pictures.
@MainActor
private enum WelcomeSample {
    static let actions = WelcomeGuideActions(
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

    static func state(_ step: WelcomeStep, _ permissions: WelcomePermissionsState? = nil) -> WelcomeGuideState {
        let steps = WelcomeStep.allCases
        return WelcomeGuideState(
            flow: WelcomeFlow(steps: steps, index: steps.firstIndex(of: step) ?? 0),
            permissions: permissions ?? WelcomePermissionsState(microphone: .allowed, systemAudio: .notAsked, screenRecording: .denied),
            folder: WelcomeFolderState(
                folderPath: "/Users/anna/Library/Application Support/Lean Memo", isCloudSynced: false, canChangeFolder: true, isMoving: false,
                fileVault: .on),
            model: TranscriptionPaneState(
                modelName: "Whisper large-v3 turbo", modelBytes: 875_073_173, model: .notInstalled, language: .auto, vocabulary: ""),
            calls: WelcomeCallsState(autoRecord: true, consentLine: ConsentLine.text(for: .english)),
            openAtLogin: OpenAtLoginState(isOn: false), updates: AutomaticUpdatesState(isAvailable: true, isOn: true),
            shortcuts: [
                WelcomeShortcut(action: .toggleNote, display: "⌃⌥N"), WelcomeShortcut(action: .pause, display: "⌃⌥P"),
                WelcomeShortcut(action: .muteMic, display: "⌃⌥M"), WelcomeShortcut(action: .screenshot, display: "⌃⌥S"),
            ],
            license: LicensePaneState(form: .unlicensed))
    }
}
