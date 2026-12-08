// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// Where Lean Memo lives, and how to start a note.
struct ReadyStep: View {
    let noteShortcut: String?
    private static let stripWidth = LaunchNoticeView.surfaceWidth
    /// The distance of the icon's middle from the strip's middle: the strip's half width less its padding and half an icon.
    private static let pointerOffset = stripWidth / 2 - 12 - 9
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .center) {
            VStack(spacing: 34) {
                VStack(spacing: 2) {
                    menuBar
                    Miniature(scale: 1, trim: ScreenSurface.margin) {
                        LaunchNoticeView(
                            state: LaunchNoticeState(isEnabled: true, showsPointer: true, pointerOffset: Self.pointerOffset), dismiss: {},
                            animatesAppearance: false, announces: false)
                    }
                }
                Text(noteShortcut.map { t("welcome.ready.shortcut", $0) } ?? t("welcome.ready.noShortcut"))
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 12)
        }
    }

    private var menuBar: some View {
        HStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "wifi").foregroundStyle(.white.opacity(0.55))
            Image(systemName: "battery.100percent").foregroundStyle(.white.opacity(0.55))
            MenuBarIconView(kind: .idle)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(width: Self.stripWidth, height: 28)
        .background(BrandColor.Screen.deep, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}
