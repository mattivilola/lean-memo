// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct PopoverView: View {
    public static let width: CGFloat = 340

    private let state: PopoverState
    private let actions: PopoverActions
    private let meter: LiveMeter
    private let t = Strings()

    public init(state: PopoverState, actions: PopoverActions, meter: LiveMeter) {
        self.state = state
        self.actions = actions
        self.meter = meter
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                if let version = state.updates.availableVersion { UpdateRow(version: version, actions: actions) }
                StatusHeader(
                    status: state.status, callEnded: state.callEnded, meter: meter, actions: actions,
                    automaticScreenshots: state.automaticScreenshots)
                HStack(spacing: 8) {
                    primaryAction
                    if state.status != .unlicensed { screenshotButton }
                }
                .fixedSize(horizontal: false, vertical: true)
                if isRecordingOrPaused {
                    secondaryActions
                    if case .recording = state.status { LevelMeters(meter: meter) }
                }
                if let app = state.liveCall { liveCallRow(app) }
                ForEach(state.attention, id: \.self) { item in
                    AttentionRow(item: item, actions: actions)
                }
                if state.needsSpeechModel { SpeechModelRow(actions: actions) }
            }
            .padding(16)
            .background(alignment: .top) {
                LinearGradient(colors: [BrandColor.accent.opacity(0.10), BrandColor.accent.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 120)
                    .accessibilityHidden(true)
            }
            Divider()
            TodayList(sessions: state.sessions, actions: actions)
            Divider()
            footer
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var isRecordingOrPaused: Bool {
        switch state.status {
        case .recording, .paused: true
        default: false
        }
    }

    // MARK: Actions

    @ViewBuilder private var primaryAction: some View {
        switch state.status {
        case .idle:
            Button(t("action.startNote"), action: actions.startNote)
                .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent))
                .help(tooltip(t("action.startNote"), state.shortcuts.toggleNote))
        case .detected:
            Button(t("action.recordNow"), action: actions.startNote)
                .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent))
        case .recording, .paused:
            Button(t("action.stop"), action: actions.stop)
                .buttonStyle(ProminentButtonStyle(fill: BrandColor.recording))
                .help(tooltip(t("action.stop"), state.shortcuts.toggleNote))
        case .disabled:
            Button(t("action.turnOn"), action: actions.turnOn)
                .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent))
        case .unlicensed:
            licenseActions
        }
    }

    private var licenseActions: some View {
        VStack(spacing: 8) {
            Button(t("action.buy"), action: actions.buyLicense)
                .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent))
            Button(action: actions.showLicenseSettings) { Text(t("action.enterKey")).frame(maxWidth: .infinity, maxHeight: .infinity) }
                .secondaryButton()
                .controlSize(.large)
                .fixedSize(horizontal: false, vertical: true)
            Text(t("license.terms"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Never while paused: a picture would show what the pause is meant to leave out.
    private var screenshotButton: some View {
        Button(action: actions.takeScreenshot) {
            Image(systemName: "camera")
                .frame(maxHeight: .infinity)
        }
        .secondaryButton()
        .controlSize(.large)
        .disabled(state.status == .paused)
        .accessibilityLabel(t("action.screenshot"))
        .help(tooltip(t("action.screenshot"), state.shortcuts.screenshot))
    }

    private var secondaryActions: some View {
        HStack(spacing: 8) {
            if case .paused = state.status {
                Button(action: actions.resume) { Label(t("action.resume"), systemImage: "play.fill").frame(maxWidth: .infinity, maxHeight: .infinity) }
                    .help(tooltip(t("action.resume"), state.shortcuts.pause))
            } else {
                Button(action: actions.pause) { Label(t("action.pause"), systemImage: "pause.fill").frame(maxWidth: .infinity, maxHeight: .infinity) }
                    .help(tooltip(t("action.pause"), state.shortcuts.pause))
            }
            if case .recording(_, let isMuted) = state.status {
                Button(action: actions.toggleMicrophoneMute) {
                    Label(isMuted ? t("action.unmute") : t("action.mute"), systemImage: isMuted ? "mic.fill" : "mic.slash.fill")
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .help(tooltip(isMuted ? t("action.unmute") : t("action.mute"), state.shortcuts.muteMicrophone))
            }
        }
        .secondaryButton()
        .controlSize(.large)
        .labelStyle(.titleAndIcon)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func liveCallRow(_ app: String) -> some View {
        HStack {
            Text(t("call.inProgress", app))
                .font(.callout)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button(t("action.record"), action: actions.recordLiveCall)
                .secondaryButton()
        }
    }

    private func tooltip(_ title: String, _ shortcut: String?) -> String {
        shortcut.map { "\(title) (\($0))" } ?? title
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button(action: actions.openRecordingsFolder) {
                Label(t("footer.openFolder"), systemImage: "folder")
            }
            .buttonStyle(.borderless)
            Spacer()
            Menu {
                Button(t("menu.settings"), action: actions.showSettings)
                    .keyboardShortcut(",")
                Button(t("menu.checkForUpdates"), action: actions.checkForUpdates)
                    .disabled(!state.updates.canCheck)
                Divider()
                if case .disabled = state.status {
                    Button(t("footer.turnOn"), action: actions.turnOn)
                } else {
                    Button(t("footer.turnOff"), action: actions.turnOff)
                }
                Divider()
                Button(t("footer.quit"), action: actions.quit)
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(t("action.more"))
            .help(t("action.more"))
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Update

private struct UpdateRow: View {
    let version: String
    let actions: PopoverActions
    private let t = Strings()

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(BrandColor.accent)
                .accessibilityHidden(true)
            Text(t("updates.available", version))
                .font(.callout)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button(t("updates.install"), action: actions.checkForUpdates)
                .secondaryButton()
                .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Header

private struct StatusHeader: View {
    let status: PopoverState.Status
    let callEnded: Bool
    let meter: LiveMeter
    let actions: PopoverActions
    let automaticScreenshots: AutomaticScreenshotsStatus
    private let t = Strings()

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                StateDot(status: status)
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 8)
            }
            .accessibilityElement(children: .combine)
            if automaticScreenshots != .off, case .recording = status {
                Button(action: actions.toggleAutomaticScreenshots) {
                    AutomaticScreenshotsSymbol(isOnHold: automaticScreenshots == .onHold)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 24, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(toggleTitle)
                .accessibilityLabel(toggleTitle)
                .accessibilityValue(automaticScreenshots == .onHold ? t("indicator.autoScreenshotsOnHold") : t("indicator.autoScreenshots"))
            }
            if showsElapsed {
                Text(ElapsedTime.string(meter.elapsed))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var toggleTitle: String {
        automaticScreenshots == .onHold ? t("action.resumeAutoScreenshots") : t("action.pauseAutoScreenshots")
    }

    private var showsElapsed: Bool {
        switch status {
        case .recording, .paused: true
        default: false
        }
    }

    private var title: String {
        switch status {
        case .recording where callEnded, .paused where callEnded: t("status.callEnded")
        case .disabled: t("status.disabled")
        case .idle(let autoRecord): autoRecord ? t("status.listening") : t("status.ready")
        case .detected(let app): t("status.detected", app)
        case .recording(_, true): t("status.recordingMuted")
        case .recording(let app, false): t("status.recording", app ?? t("note.title"))
        case .paused: t("status.paused")
        case .unlicensed: t("status.unlicensed")
        }
    }
}

private struct StateDot: View {
    let status: PopoverState.Status
    private let ring = Color(nsColor: .windowBackgroundColor)

    var body: some View {
        AppIcon(size: 30)
            .saturation(isDisabled ? 0 : 1)
            .opacity(isDisabled ? 0.45 : 1)
            .overlay(alignment: .bottomTrailing) { badge.offset(x: 4, y: 4) }
    }

    private var isDisabled: Bool {
        switch status {
        case .disabled, .unlicensed: true
        default: false
        }
    }

    @ViewBuilder private var badge: some View {
        switch status {
        case .recording(_, false):
            RecordingBadge(diameter: 10, color: BrandColor.recording, ring: ring)
        case .recording(_, true):
            Circle().strokeBorder(BrandColor.recording, lineWidth: 2).frame(width: 10, height: 10)
                .background(ring, in: Circle()).padding(2)
        case .paused:
            RecordingBadge(diameter: 10, color: BrandColor.paused, ring: ring)
        case .idle, .detected, .disabled, .unlicensed:
            EmptyView()
        }
    }
}

// MARK: - Meters

private struct LevelMeters: View {
    let meter: LiveMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let t = Strings()

    var body: some View {
        VStack(spacing: 6) {
            row(t("meter.you"), level: meter.microphoneLevel)
            row(t("meter.call"), level: meter.systemLevel)
        }
    }

    private func row(_ label: String, level: Float) -> some View {
        let fraction = LiveMeter.barFraction(for: level)
        let isActive = fraction > 0.1
        return HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Capsule()
                .fill(.quaternary)
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(BrandColor.accent)
                            .frame(width: reduceMotion ? proxy.size.width : proxy.size.width * fraction)
                            .opacity(reduceMotion && !isActive ? 0.3 : 1)
                    }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(isActive ? t("meter.active") : t("meter.silent"))
    }
}

// MARK: - Attention

private struct AttentionRow: View {
    let item: AttentionItem
    let actions: PopoverActions
    private let t = Strings()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(BrandColor.attention)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(actionTitle, action: perform)
                    if item == .diskSpaceLow || item == .screenRecordingPermission { Button(t("attention.dismiss")) { actions.dismiss(item) } }
                }
                .secondaryButton()
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var message: String {
        switch item {
        case .microphonePermission: t("attention.microphone.message")
        case .systemAudioSilent: t("attention.systemAudio.message")
        case .recordingFailed: t("attention.failed.message")
        case .storageUnavailable: t("attention.storage.message")
        case .diskSpaceLow: t("attention.disk.message")
        case .screenRecordingPermission: t("attention.screenRecording.message")
        }
    }

    private var actionTitle: String {
        switch item {
        case .microphonePermission, .systemAudioSilent, .screenRecordingPermission: t("attention.privacy.action")
        case .storageUnavailable: t("attention.storage.action")
        case .recordingFailed: t("attention.dismiss")
        case .diskSpaceLow: t("attention.disk.action")
        }
    }

    private func perform() {
        switch item {
        case .microphonePermission, .systemAudioSilent, .screenRecordingPermission: actions.openPrivacySettings(item)
        case .storageUnavailable: actions.showFolderSetting()
        case .recordingFailed: actions.dismiss(item)
        case .diskSpaceLow: actions.showStorageSetting()
        }
    }
}

private struct SpeechModelRow: View {
    let actions: PopoverActions
    private let t = Strings()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "captions.bubble.fill")
                .foregroundStyle(BrandColor.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(t("attention.model.message"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(t("attention.model.action"), action: actions.showTranscriptionSettings)
                    Button(t("attention.dismiss"), action: actions.dismissSpeechModelPrompt)
                }
                .secondaryButton()
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Today

private struct TodayList: View {
    private static let maximumHeight: CGFloat = 188

    let sessions: [SessionRowState]
    let actions: PopoverActions
    @State private var contentHeight: CGFloat = 0
    private let t = Strings()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t("today.title"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            if sessions.isEmpty {
                Text(t("today.empty"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(sessions) { session in
                            SessionRow(session: session, actions: actions)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                }
                .frame(height: min(contentHeight, Self.maximumHeight))
            }
            OpenLibraryRow(action: actions.showLibrary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

private struct OpenLibraryRow: View {
    let action: () -> Void
    @State private var isHovering = false
    private let t = Strings()

    var body: some View {
        Button(action: action) {
            HStack {
                Label(t("library.open"), systemImage: "books.vertical")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .background(isHovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("l")
        .onHover { isHovering = $0 }
        .help(t("library.open"))
    }
}

private struct SessionRow: View {
    private enum Mode { case normal, renaming, confirmingDelete }
    private enum ActionFocus: Hashable { case finder, rename, delete, field }

    let session: SessionRowState
    let actions: PopoverActions
    @State private var mode = Mode.normal
    @State private var draft = ""
    @State private var isHovering = false
    @FocusState private var focus: ActionFocus?
    private let t = Strings()

    var body: some View {
        Group {
            switch mode {
            case .normal: normalRow
            case .renaming: renameRow
            case .confirmingDelete: confirmRow
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .background(mode == .normal && isHovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(t("row.openInLibrary"), systemImage: "books.vertical") { actions.showSession(session.id) }
            Divider()
            Button(t("row.showInFinder"), systemImage: "folder") { actions.showInFinder(session.id) }
            Button(t("row.rename"), systemImage: "pencil", action: beginRename)
            if !isRecording {
                Button(t("row.delete"), systemImage: "trash") { mode = .confirmingDelete }
            }
        }
    }

    private var isRecording: Bool { session.duration == nil }

    private var showsActions: Bool { isHovering || focus == .finder || focus == .rename || focus == .delete }

    private var normalRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title)
                    .lineLimit(1)
                // On one line when it fits, with the transcript state on a line of its own when it does not.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        startAndInterruption
                        transcriptState
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 1) {
                        startAndInterruption
                        HStack(spacing: 6) { transcriptState }
                    }
                }
                .lineLimit(1)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .help(t("row.openInLibrary"))
            .accessibilityElement(children: .combine)
            .accessibilityValue(durationText)
            Spacer(minLength: 8)
            ZStack(alignment: .trailing) {
                Text(durationText)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .opacity(showsActions ? 0 : 1)
                    .accessibilityHidden(true)
                HStack(spacing: 2) {
                    iconButton("folder", "row.showInFinder", .finder) { actions.showInFinder(session.id) }
                    iconButton("pencil", "row.rename", .rename, action: beginRename)
                    if !isRecording {
                        iconButton("trash", "row.delete", .delete) { mode = .confirmingDelete }
                    }
                }
                .opacity(showsActions ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { actions.showSession(session.id) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(t("row.openInLibrary"))
    }

    private var startAndInterruption: some View {
        HStack(spacing: 6) {
            Text(session.startedAt, format: .dateTime.hour().minute())
                .monospacedDigit()
            if session.isInterrupted {
                Label(t("today.interrupted"), systemImage: "exclamationmark.circle")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(BrandColor.paused)
            }
        }
    }

    @ViewBuilder private var transcriptState: some View {
        switch session.transcript {
        case .none:
            EmptyView()
        case .waiting:
            Text(t("transcript.waiting"))
        case .transcribing(let percent):
            Text(t("transcript.transcribing", percent)).monospacedDigit()
        case .failed:
            Label(t("transcript.failed"), systemImage: "exclamationmark.circle")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(BrandColor.paused)
            Button(t("transcript.retry")) { actions.retryTranscript(session.id) }
                .buttonStyle(.borderless)
                .tint(BrandColor.accent)
        }
    }

    private var durationText: String {
        session.duration.map(ElapsedTime.string) ?? t("today.recording")
    }

    private func iconButton(_ symbol: String, _ key: String, _ target: ActionFocus, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .focused($focus, equals: target)
        .accessibilityLabel(t(key))
        .help(t(key))
    }

    private var renameRow: some View {
        TextField(t("row.renameField"), text: $draft)
            .textFieldStyle(.roundedBorder)
            .focused($focus, equals: .field)
            .onSubmit(commitRename)
            .onExitCommand { mode = .normal }
            .padding(.vertical, 6)
    }

    private var confirmRow: some View {
        HStack(spacing: 8) {
            Text(t("row.deletePrompt"))
                .font(.callout)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button(t("action.cancel")) { mode = .normal }
                .secondaryButton()
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            Button(t("row.deleteConfirm")) { actions.delete(session.id) }
                .secondaryButton()
                .controlSize(.small)
                .tint(BrandColor.recording)
        }
        .padding(.vertical, 6)
    }

    private func beginRename() {
        draft = session.title
        mode = .renaming
        focus = .field
    }

    private func commitRename() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, title != session.title { actions.rename(session.id, title) }
        mode = .normal
    }
}
