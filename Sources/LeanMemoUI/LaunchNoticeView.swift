// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public struct LaunchNoticeState: Equatable, Sendable {
    public var isEnabled: Bool
    public var showsPointer: Bool
    /// Horizontal distance of the pointer from the middle of the surface; positive is to the right.
    public var pointerOffset: CGFloat

    public init(isEnabled: Bool, showsPointer: Bool, pointerOffset: CGFloat = 0) {
        self.isEnabled = isEnabled
        self.showsPointer = showsPointer
        self.pointerOffset = pointerOffset
    }
}

/// A rounded rectangle with an optional pointer on its top edge, drawn as one shape.
struct NoticeShape: InsettableShape {
    static let pointerSize = CGSize(width: 12, height: 6)

    let cornerRadius: CGFloat
    let pointerOffset: CGFloat?
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let area = rect.insetBy(dx: inset, dy: inset)
        let top = pointerOffset == nil ? 0 : Self.pointerSize.height
        let body = CGRect(x: area.minX, y: area.minY + top, width: area.width, height: area.height - top)
        var path = RoundedRectangle(cornerRadius: cornerRadius - inset, style: .continuous).path(in: body)
        if let pointerOffset {
            let limit = body.width / 2 - cornerRadius - Self.pointerSize.width / 2
            let x = body.midX + min(max(pointerOffset, -limit), limit)
            var pointer = Path()
            pointer.move(to: CGPoint(x: x - Self.pointerSize.width / 2, y: body.minY + 0.5))
            pointer.addLine(to: CGPoint(x: x, y: area.minY))
            pointer.addLine(to: CGPoint(x: x + Self.pointerSize.width / 2, y: body.minY + 0.5))
            pointer.closeSubpath()
            path = path.union(pointer)
        }
        return path
    }

    func inset(by amount: CGFloat) -> NoticeShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

/// A short notice that the app has started, shown once under the menu-bar icon. The panel is larger than the
/// surface by `ScreenSurface.margin`.
public struct LaunchNoticeView: View {
    public static let surfaceWidth: CGFloat = 320

    private let state: LaunchNoticeState
    private let dismiss: () -> Void
    private let animatesAppearance: Bool
    private let announces: Bool
    @State private var hasAppeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let t = Strings()

    public init(state: LaunchNoticeState, dismiss: @escaping () -> Void) {
        self.init(state: state, dismiss: dismiss, animatesAppearance: true)
    }

    /// `announces` is false for a picture of the notice, which must not speak to VoiceOver.
    init(state: LaunchNoticeState, dismiss: @escaping () -> Void, animatesAppearance: Bool, announces: Bool = true) {
        self.state = state
        self.dismiss = dismiss
        self.animatesAppearance = animatesAppearance
        self.announces = announces
    }

    public var body: some View {
        let isShown = hasAppeared || !animatesAppearance
        HStack(spacing: 12) {
            AppIcon(size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(t("launch.title"))
                    .font(.headline)
                    .foregroundStyle(BrandColor.Screen.ink)
                Text(state.isEnabled ? t("launch.subtitle") : t("launch.subtitle.off"))
                    .font(.subheadline)
                    .foregroundStyle(BrandColor.Screen.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .padding(.top, state.showsPointer ? NoticeShape.pointerSize.height : 0)
        .frame(width: Self.surfaceWidth)
        .screenSurface(NoticeShape(cornerRadius: 14, pointerOffset: state.showsPointer ? state.pointerOffset : nil))
        .contentShape(Rectangle())
        .onTapGesture(perform: dismiss)
        .padding(ScreenSurface.margin)
        .scaleEffect(isShown || reduceMotion ? 1 : 0.96, anchor: state.showsPointer ? .top : .center)
        .opacity(isShown ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .task { if announces { AccessibilityNotification.Announcement(t("launch.title")).post() } }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.25)) { hasAppeared = true }
        }
    }
}
