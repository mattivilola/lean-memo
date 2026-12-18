// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public enum BannerViewState: Equatable, Sendable {
    case countdown(app: String, deadline: Date)
    case recordingStarted(app: String)
}

public struct BannerActions {
    public var skip: () -> Void
    public var recordNow: () -> Void
    public var neverRecord: () -> Void
    public var copyConsentLine: () -> Void
    public var close: () -> Void

    public init(
        skip: @escaping () -> Void, recordNow: @escaping () -> Void, neverRecord: @escaping () -> Void,
        copyConsentLine: @escaping () -> Void, close: @escaping () -> Void
    ) {
        self.skip = skip
        self.recordNow = recordNow
        self.neverRecord = neverRecord
        self.copyConsentLine = copyConsentLine
        self.close = close
    }
}

/// The content of the detection panel: a lit screen surface with transparent room around it for its shadow.
public struct BannerView: View {
    public static let surfaceWidth: CGFloat = 392

    private let state: BannerViewState
    private let actions: BannerActions
    private let animatesAppearance: Bool
    private let announces: Bool
    @State private var hasAppeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let t = Strings()

    public init(state: BannerViewState, actions: BannerActions) {
        self.init(state: state, actions: actions, animatesAppearance: true)
    }

    /// `announces` is false for a picture of the banner, which must not speak to VoiceOver.
    init(state: BannerViewState, actions: BannerActions, animatesAppearance: Bool, announces: Bool = true) {
        self.state = state
        self.actions = actions
        self.animatesAppearance = animatesAppearance
        self.announces = announces
    }

    public var body: some View {
        let isShown = hasAppeared || !animatesAppearance
        Group {
            switch state {
            case .countdown(let app, let deadline):
                CountdownBanner(app: app, deadline: deadline, actions: actions)
            case .recordingStarted(let app):
                StartedBanner(app: app, actions: actions)
            }
        }
        .frame(width: Self.surfaceWidth)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .screenSurface(cornerRadius: 16)
        .padding(ScreenSurface.margin)
        .scaleEffect(isShown || reduceMotion ? 1 : 0.96)
        .opacity(isShown ? 1 : 0)
        .accessibilityElement(children: .contain)
        .task(id: announcement) { if announces { AccessibilityNotification.Announcement(announcement).post() } }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.25)) { hasAppeared = true }
        }
    }

    private var announcement: String {
        switch state {
        case .countdown(let app, _): t("status.detected", app)
        case .recordingStarted(let app): t("banner.recording", app)
        }
    }
}

struct AppIcon: View {
    let size: CGFloat
    @Environment(\.brandArtwork) private var artwork

    var body: some View {
        artwork?.appIcon
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct CountdownBanner: View {
    let app: String
    let deadline: Date
    let actions: BannerActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.holdsIllustrationsStill) private var holdsStill
    @State private var isWindowVisible = false
    private let powerMonitor = PowerMonitor.shared
    private let t = Strings()

    private var isPaused: Bool {
        AnimationActivityPolicy.shouldPauseTimeline(holdsStill: holdsStill, windowVisible: isWindowVisible)
    }

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(size: 44)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("status.detected", app))
                        .font(.headline)
                        .foregroundStyle(BrandColor.Screen.ink)
                        .lineLimit(1)
                    TimelineView(.animation(minimumInterval: 1, paused: isPaused)) { context in
                        let remaining = max(deadline.timeIntervalSince(context.date), 0)
                        Text(t("banner.countdown", Int(remaining.rounded(.up))))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(BrandColor.Screen.muted)
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
                buttons
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 15)
        .overlay(alignment: .bottomLeading) {
            let coarseStep = reduceMotion || powerMonitor.isLowPowerModeEnabled
            TimelineView(.animation(minimumInterval: coarseStep ? 1 : 1.0 / 30, paused: isPaused)) { context in
                let remaining = max(deadline.timeIntervalSince(context.date), 0)
                CountdownLine(fraction: (coarseStep ? remaining.rounded(.up) : remaining) / CaptureStateMachine.countdown)
            }
        }
        .onWindowVisibilityChange { isWindowVisible = $0 }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button(t("banner.skip"), action: actions.skip)
                .buttonStyle(ScreenButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
            Button(t("action.recordNow"), action: actions.recordNow)
                .buttonStyle(ScreenButtonStyle(kind: .secondary))
            Spacer(minLength: 0)
            Menu {
                Button(t("banner.never", app), action: actions.neverRecord)
                Button(t("banner.copyConsent"), action: actions.copyConsentLine)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.button)
            .buttonStyle(ScreenButtonStyle(kind: .icon))
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(t("action.more"))
            .help(t("action.more"))
        }
    }
}

/// The countdown: a thin glowing line along the bottom edge that drains to nothing.
private struct CountdownLine: View {
    let fraction: Double

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        Rectangle()
            .fill(BrandColor.Screen.accent)
            .frame(height: 3)
            .shadow(color: BrandColor.Screen.accent.opacity(0.8), radius: 4)
            .scaleEffect(x: clamped, y: 1, anchor: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .accessibilityHidden(true)
    }
}

private struct StartedBanner: View {
    let app: String
    let actions: BannerActions
    @State private var copied = false
    private let t = Strings()

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(size: 44)
                .overlay(alignment: .bottomTrailing) {
                    RecordingBadge(diameter: 10, color: BrandColor.Screen.recording, ring: BrandColor.Screen.deep, breathes: true)
                        .offset(x: 4, y: 4)
                }
            VStack(alignment: .leading, spacing: 8) {
                Text(t("banner.recording", app))
                    .font(.headline)
                    .foregroundStyle(BrandColor.Screen.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)
                Button(copied ? t("banner.copied") : t("banner.copyConsent"), action: copy)
                    .buttonStyle(ScreenButtonStyle(kind: .secondary))
                    .fixedSize()
            }
            Spacer(minLength: 0)
            Button(action: actions.close) {
                Image(systemName: "xmark")
            }
            .buttonStyle(ScreenButtonStyle(kind: .icon))
            .accessibilityLabel(t("action.close"))
            .help(t("action.close"))
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(14)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func copy() {
        actions.copyConsentLine()
        copied = true
    }
}
