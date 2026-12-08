// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public enum WelcomeLayout {
    /// The fixed size of the guide's window content.
    public static let windowSize = CGSize(width: 680, height: 560)
    static let headerHeight: CGFloat = 84
    static let footerHeight: CGFloat = 60
    /// The width of the forms, the same as in Settings.
    static let formWidth = SettingsLayout.paneWidth
    static let stepAnimation: Animation = .easeInOut(duration: 0.25)
}

extension EnvironmentValues {
    /// Pictures of the app's own panels hold still instead of counting down, for snapshots and the website's images.
    @Entry var holdsIllustrationsStill = false
}

/// A form as wide as the Settings panes, for the guide's steps that ask for something.
struct WelcomeForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .frame(width: WelcomeLayout.formWidth)
            .fixedSize(horizontal: false, vertical: true)
            .tint(BrandColor.accent)
    }
}

/// The room a step has: it scrolls when its content is taller than the window leaves, and keeps still when it fits.
struct StepContainer<Content: View>: View {
    let alignment: Alignment
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height, alignment: alignment)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// A line of text above a form, aligned with the text under the form's sections.
struct StepIntro: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: WelcomeLayout.formWidth - 60, alignment: .leading)
    }
}

/// A symbol in an accent tile, a headline and a sentence.
struct WelcomePoint: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(BrandColor.accent)
                .frame(width: 42, height: 42)
                .background(BrandColor.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shows `content` at `scale` and takes up only the space it takes after scaling, less `trim` on every side at full size.
/// The panels' transparent margins for shadow and glow reach beyond what the layout counts.
struct Miniature<Content: View>: View {
    let scale: CGFloat
    let trim: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        MiniatureLayout(scale: scale, trim: trim) {
            content.fixedSize().scaleEffect(scale)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct MiniatureLayout: Layout {
    let scale: CGFloat
    let trim: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: max(size.width - 2 * trim, 0) * scale, height: max(size.height - 2 * trim, 0) * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
    }
}

/// A slice of a dark menu bar with the menu-bar icon in some of its states.
struct MenuBarStrip<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 14) { content }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(BrandColor.Screen.deep, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

enum MenuBarIconKind {
    case idle, detected, recording, paused, muted
}

struct MenuBarIconView: View {
    let kind: MenuBarIconKind
    @Environment(\.brandArtwork) private var artwork

    var body: some View {
        if let icons = artwork?.menuBar {
            switch kind {
            case .idle: template(icons.idle)
            case .detected: template(icons.detected)
            case .recording: original(icons.recording)
            case .paused: original(icons.paused)
            case .muted: original(icons.muted)
            }
        }
    }

    private func template(_ image: Image) -> some View {
        image.renderingMode(.template).resizable().scaledToFit().frame(width: 18, height: 18).foregroundStyle(.white)
    }

    private func original(_ image: Image) -> some View {
        image.renderingMode(.original).resizable().scaledToFit().frame(width: 18, height: 18)
    }
}
