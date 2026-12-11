// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// Whether Lean Memo takes screenshots by itself during the recording that is running.
public enum AutomaticScreenshotsStatus: Equatable, Sendable {
    case off
    case on
    /// On in Settings, and paused by the person for this recording.
    case onHold
}

/// A camera with a clock for automatic screenshots, struck through while they are on hold.
struct AutomaticScreenshotsSymbol: View {
    let isOnHold: Bool

    var body: some View {
        if isOnHold {
            Image(systemName: "camera.badge.clock.fill")
                .opacity(0.55)
                .overlay { Slash().stroke(style: StrokeStyle(lineWidth: 3.5, lineCap: .round)).blendMode(.destinationOut) }
                .overlay { Slash().stroke(.foreground, style: StrokeStyle(lineWidth: 1.5, lineCap: .round)) }
                .compositingGroup()
        } else {
            Image(systemName: "camera.badge.clock.fill")
        }
    }

    /// From the top leading to the bottom trailing corner, a little taller than the glyph.
    private struct Slash: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY - rect.height * 0.1))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY + rect.height * 0.1))
            return path
        }
    }
}

public enum RecordingIndicatorState: Equatable, Sendable {
    case recording, muted, paused
}

public struct RecordingIndicatorActions {
    public var stop: () -> Void
    public var pause: () -> Void
    public var resume: () -> Void
    public var toggleMicrophoneMute: () -> Void
    public var takeScreenshot: () -> Void
    public var toggleAutomaticScreenshots: () -> Void

    public init(
        stop: @escaping () -> Void, pause: @escaping () -> Void, resume: @escaping () -> Void,
        toggleMicrophoneMute: @escaping () -> Void, takeScreenshot: @escaping () -> Void,
        toggleAutomaticScreenshots: @escaping () -> Void
    ) {
        self.stop = stop
        self.pause = pause
        self.resume = resume
        self.toggleMicrophoneMute = toggleMicrophoneMute
        self.takeScreenshot = takeScreenshot
        self.toggleAutomaticScreenshots = toggleAutomaticScreenshots
    }
}

/// A small floating chip that shows the recording state and elapsed time; clicking it opens the controls.
public struct RecordingIndicatorView: View {
    private let state: RecordingIndicatorState
    private let meter: LiveMeter
    private let actions: RecordingIndicatorActions
    private let automaticScreenshots: AutomaticScreenshotsStatus
    @Environment(\.brandArtwork) private var artwork
    private let t = Strings()

    /// `automaticScreenshots` adds a small camera that pauses and resumes them: Lean Memo takes screenshots by itself during this recording.
    public init(
        state: RecordingIndicatorState, meter: LiveMeter, actions: RecordingIndicatorActions,
        automaticScreenshots: AutomaticScreenshotsStatus = .off
    ) {
        self.state = state
        self.meter = meter
        self.actions = actions
        self.automaticScreenshots = state == .paused ? .off : automaticScreenshots
    }

    public var body: some View {
        HStack(spacing: 0) {
            controls
            if state != .paused {
                iconButton(microphoneTitle, color: state == .muted ? BrandColor.Screen.recording : BrandColor.Screen.muted,
                           action: actions.toggleMicrophoneMute) {
                    Image(systemName: state == .muted ? "mic.slash.fill" : "mic.fill")
                }
                iconButton(t("action.screenshot"), action: actions.takeScreenshot) { Image(systemName: "camera.fill") }
            }
            if automaticScreenshots != .off {
                iconButton(toggleTitle, action: actions.toggleAutomaticScreenshots) {
                    AutomaticScreenshotsSymbol(isOnHold: automaticScreenshots == .onHold)
                }
            }
        }
        .padding(.trailing, state == .paused ? 0 : 7)
        .fixedSize()
        .screenSurface(cornerRadius: 11)
        .padding(ScreenSurface.margin)
    }

    private var controls: some View {
        Menu {
            Button(t("action.stop"), action: actions.stop)
            if state == .paused {
                Button(t("action.resume"), action: actions.resume)
            } else {
                Button(t("action.pause"), action: actions.pause)
                Button(microphoneTitle, action: actions.toggleMicrophoneMute)
            }
            if state != .paused {
                Divider()
                Button(t("action.screenshot"), action: actions.takeScreenshot)
                if automaticScreenshots != .off { Button(toggleTitle, action: actions.toggleAutomaticScreenshots) }
            }
        } label: {
            HStack(spacing: 8) {
                artwork?.symbol
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 13, height: 13)
                    .foregroundStyle(BrandColor.Screen.accent)
                    .accessibilityHidden(true)
                dot
                Text(ElapsedTime.string(meter.elapsed))
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(BrandColor.Screen.ink)
            }
            .padding(.leading, 11)
            .padding(.trailing, state == .paused ? 11 : 4)
            .padding(.vertical, 6)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(t("indicator.label"))
        .accessibilityValue(stateDescription)
    }

    private func iconButton(
        _ title: String, color: Color = BrandColor.Screen.muted, action: @escaping () -> Void,
        @ViewBuilder symbol: () -> some View
    ) -> some View {
        Button(action: action) {
            symbol()
                .font(.caption)
                .foregroundStyle(color)
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private var microphoneTitle: String {
        state == .muted ? t("action.unmute") : t("action.mute")
    }

    private var toggleTitle: String {
        automaticScreenshots == .onHold ? t("action.resumeAutoScreenshots") : t("action.pauseAutoScreenshots")
    }

    @ViewBuilder private var dot: some View {
        switch state {
        case .recording:
            RecordingBadge(diameter: 9, color: BrandColor.Screen.recording, ring: .clear, breathes: true)
        case .muted:
            Circle().strokeBorder(BrandColor.Screen.recording, lineWidth: 2).frame(width: 9, height: 9).padding(2)
        case .paused:
            Image(systemName: "pause.fill").font(.caption2).foregroundStyle(BrandColor.Screen.paused).frame(width: 13)
        }
    }

    private var stateDescription: String {
        switch automaticScreenshots {
        case .off: stateName
        case .on: "\(stateName). \(t("indicator.autoScreenshots"))"
        case .onHold: "\(stateName). \(t("indicator.autoScreenshotsOnHold"))"
        }
    }

    private var stateName: String {
        switch state {
        case .recording: t("statusItem.recording")
        case .muted: t("statusItem.muted")
        case .paused: t("statusItem.paused")
        }
    }
}
