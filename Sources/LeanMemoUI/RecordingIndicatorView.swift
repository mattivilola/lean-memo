// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public enum RecordingIndicatorState: Equatable, Sendable {
    case recording, muted, paused
}

public struct RecordingIndicatorActions {
    public var stop: () -> Void
    public var pause: () -> Void
    public var resume: () -> Void
    public var toggleMicrophoneMute: () -> Void

    public init(
        stop: @escaping () -> Void, pause: @escaping () -> Void, resume: @escaping () -> Void,
        toggleMicrophoneMute: @escaping () -> Void
    ) {
        self.stop = stop
        self.pause = pause
        self.resume = resume
        self.toggleMicrophoneMute = toggleMicrophoneMute
    }
}

/// A small floating chip that shows the recording state and elapsed time; clicking it opens the controls.
public struct RecordingIndicatorView: View {
    private let state: RecordingIndicatorState
    private let meter: LiveMeter
    private let actions: RecordingIndicatorActions
    private let showsAutomaticScreenshots: Bool
    @Environment(\.brandArtwork) private var artwork
    private let t = Strings()

    /// `showsAutomaticScreenshots` adds a small camera: Lean Memo takes screenshots by itself during this recording.
    public init(state: RecordingIndicatorState, meter: LiveMeter, actions: RecordingIndicatorActions, showsAutomaticScreenshots: Bool = false) {
        self.state = state
        self.meter = meter
        self.actions = actions
        self.showsAutomaticScreenshots = showsAutomaticScreenshots && state != .paused
    }

    public var body: some View {
        Menu {
            Button(t("action.stop"), action: actions.stop)
            if state == .paused {
                Button(t("action.resume"), action: actions.resume)
            } else {
                Button(t("action.pause"), action: actions.pause)
                Button(state == .muted ? t("action.unmute") : t("action.mute"), action: actions.toggleMicrophoneMute)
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
                if showsAutomaticScreenshots {
                    Image(systemName: "camera.fill")
                        .font(.caption)
                        .foregroundStyle(BrandColor.Screen.muted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .screenSurface(cornerRadius: 11)
        .padding(ScreenSurface.margin)
        .accessibilityLabel(t("indicator.label"))
        .accessibilityValue(showsAutomaticScreenshots ? "\(stateDescription). \(t("indicator.autoScreenshots"))" : stateDescription)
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
        switch state {
        case .recording: t("statusItem.recording")
        case .muted: t("statusItem.muted")
        case .paused: t("statusItem.paused")
        }
    }
}
