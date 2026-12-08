// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import SwiftUI

public struct ScreenshotNoticeState {
    public enum Kind: Sendable {
        /// A picture was saved.
        case saved
        /// A recording is paused, so no picture was taken.
        case paused
        /// Lean Memo may not record the screen yet.
        case permissionNeeded
        case failed
    }

    public var kind: Kind
    /// The picture, for `saved`.
    public var thumbnail: CGImage?
    /// The recording the picture belongs to, for `saved`; nil outside a recording.
    public var sessionTitle: String?

    public init(kind: Kind, thumbnail: CGImage? = nil, sessionTitle: String? = nil) {
        self.kind = kind
        self.thumbnail = thumbnail
        self.sessionTitle = sessionTitle
    }
}

public struct ScreenshotNoticeActions {
    public var showInFinder: () -> Void
    public var delete: () -> Void
    public var openSystemSettings: () -> Void
    /// The pointer entered or left the notice, which stays while the pointer is over it.
    public var hoverChanged: (Bool) -> Void
    public var dismiss: () -> Void

    public init(
        showInFinder: @escaping () -> Void, delete: @escaping () -> Void, openSystemSettings: @escaping () -> Void,
        hoverChanged: @escaping (Bool) -> Void, dismiss: @escaping () -> Void
    ) {
        self.showInFinder = showInFinder
        self.delete = delete
        self.openSystemSettings = openSystemSettings
        self.hoverChanged = hoverChanged
        self.dismiss = dismiss
    }
}

/// The notice after a screenshot: what happened, and for a saved picture a thumbnail with what can be done with it.
/// The panel is larger than the surface by `ScreenSurface.margin`.
public struct ScreenshotNoticeView: View {
    public static let surfaceWidth: CGFloat = 360
    static let thumbnailWidth: CGFloat = 96

    private let state: ScreenshotNoticeState
    private let actions: ScreenshotNoticeActions
    private let animatesAppearance: Bool
    @State private var hasAppeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let t = Strings()

    public init(state: ScreenshotNoticeState, actions: ScreenshotNoticeActions) {
        self.init(state: state, actions: actions, animatesAppearance: true)
    }

    init(state: ScreenshotNoticeState, actions: ScreenshotNoticeActions, animatesAppearance: Bool) {
        self.state = state
        self.actions = actions
        self.animatesAppearance = animatesAppearance
    }

    public var body: some View {
        let isShown = hasAppeared || !animatesAppearance
        Group {
            switch state.kind {
            case .saved: saved
            case .paused: message(t("screenshot.paused"), symbol: "pause.circle.fill", color: BrandColor.Screen.paused)
            case .permissionNeeded:
                message(t("screenshot.permission"), symbol: "camera.fill", color: BrandColor.Screen.accent) {
                    Button(t("screenshot.openSettings"), action: actions.openSystemSettings)
                        .buttonStyle(ScreenButtonStyle(kind: .primary))
                        .fixedSize()
                }
            case .failed: message(t("screenshot.failed"), symbol: "exclamationmark.triangle.fill", color: BrandColor.Screen.paused)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: Self.surfaceWidth)
        .screenSurface(cornerRadius: 14)
        .contentShape(Rectangle())
        .onTapGesture(perform: actions.dismiss)
        .onHover(perform: actions.hoverChanged)
        .padding(ScreenSurface.margin)
        .scaleEffect(isShown || reduceMotion ? 1 : 0.96)
        .opacity(isShown ? 1 : 0)
        .accessibilityElement(children: .contain)
        .task { AccessibilityNotification.Announcement(announcement).post() }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.25)) { hasAppeared = true }
        }
    }

    private var announcement: String {
        switch state.kind {
        case .saved: t("screenshot.saved")
        case .paused: t("screenshot.paused")
        case .permissionNeeded: t("screenshot.permission")
        case .failed: t("screenshot.failed")
        }
    }

    private var saved: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("screenshot.saved"))
                        .font(.headline)
                        .foregroundStyle(BrandColor.Screen.ink)
                    Text(state.sessionTitle ?? t("screenshot.notRecording"))
                        .font(.subheadline)
                        .foregroundStyle(BrandColor.Screen.muted)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 8) {
                    Button(t("row.showInFinder"), action: actions.showInFinder)
                        .buttonStyle(ScreenButtonStyle(kind: .secondary))
                    Button(t("screenshot.delete"), action: actions.delete)
                        .buttonStyle(ScreenButtonStyle(kind: .secondary))
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Group {
            if let image = state.thumbnail {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                BrandColor.Screen.page
            }
        }
        .frame(width: Self.thumbnailWidth)
        .frame(maxHeight: Self.thumbnailWidth * 0.75)
        .clipShape(shape)
        .overlay(shape.strokeBorder(BrandColor.Screen.ink.opacity(0.18), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private func message(_ text: String, symbol: String, color: Color) -> some View {
        message(text, symbol: symbol, color: color) { EmptyView() }
    }

    private func message(_ text: String, symbol: String, color: Color, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(color)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(text)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(BrandColor.Screen.ink)
                    .fixedSize(horizontal: false, vertical: true)
                button()
            }
            Spacer(minLength: 0)
        }
    }
}
