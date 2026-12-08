// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// A filled rounded-rectangle button for the one action that matters in a view.
struct ProminentButtonStyle: ButtonStyle {
    enum Size { case large, compact }

    let fill: Color
    var size: Size = .large

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(size == .large ? .body.weight(.semibold) : .callout.weight(.semibold))
            .foregroundStyle(BrandColor.accentInk)
            .padding(.vertical, size == .large ? 9 : 4)
            .padding(.horizontal, size == .large ? 12 : 10)
            .frame(maxWidth: size == .large ? .infinity : nil)
            .background(fill.opacity(configuration.isPressed ? 0.8 : 1), in: shape)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(shape)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size == .large ? 10 : 8, style: .continuous)
    }
}

extension View {
    /// The native bordered button, with the rounded-rectangle shape used throughout the app.
    func secondaryButton() -> some View {
        buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius: 8))
    }
}
