// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public enum ScreenSurface {
    /// Transparent room around a surface for its shadow and glow; panels must be this much larger on every side.
    public static let margin: CGFloat = 28
}

private struct ScreenSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let highContrast = contrast == .increased
        content
            .environment(\.colorScheme, .dark)
            .background {
                if highContrast {
                    shape.fill(BrandColor.Screen.deep)
                } else {
                    ZStack {
                        shape.fill(.regularMaterial)
                        shape.fill(
                            LinearGradient(
                                colors: [BrandColor.Screen.soft, BrandColor.Screen.deep], startPoint: .topLeading,
                                endPoint: .bottomTrailing)
                        )
                        .opacity(reduceTransparency ? 1 : 0.94)
                        shape.fill(
                            RadialGradient(
                                colors: [BrandColor.Screen.accent.opacity(0.10), BrandColor.Screen.accent.opacity(0)], center: .topLeading, startRadius: 0,
                                endRadius: 140))
                    }
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    .shadow(color: BrandColor.Screen.glow.opacity(0.28), radius: 22)
                }
            }
            .overlay {
                if highContrast {
                    shape.strokeBorder(BrandColor.Screen.ink.opacity(0.6), lineWidth: 1)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [BrandColor.Screen.accent.opacity(0.34), BrandColor.Screen.accent.opacity(0.06)], startPoint: .top,
                            endPoint: .bottom),
                        lineWidth: 1)
                }
            }
    }
}

extension View {
    /// The dark, softly lit surface shared by the floating panels.
    func screenSurface(cornerRadius: CGFloat) -> some View {
        screenSurface(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    func screenSurface(_ shape: some InsettableShape) -> some View {
        modifier(ScreenSurfaceModifier(shape: shape))
    }
}

/// A dot for the recording state, optionally with a glow that breathes on a two-second cycle.
struct RecordingBadge: View {
    let diameter: CGFloat
    let color: Color
    let ring: Color
    var breathes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.holdsIllustrationsStill) private var holdsStill
    @State private var isWindowVisible = false
    private let powerMonitor = PowerMonitor.shared

    private var shouldPulse: Bool {
        AnimationActivityPolicy.shouldPulseBadge(
            breathes: breathes, reduceMotion: reduceMotion, holdsStill: holdsStill,
            lowPowerMode: powerMonitor.isLowPowerModeEnabled, windowVisible: isWindowVisible)
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: diameter, height: diameter)
            .overlay(Circle().strokeBorder(ring, lineWidth: 2).padding(-2))
            .background { glow }
            .background {
                if breathes {
                    Color.clear
                        .onWindowVisibilityChange { isWindowVisible = $0 }
                }
            }
            .padding(2)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var glow: some View {
        let glowDiameter = ring == .clear ? diameter : diameter + 4
        if shouldPulse {
            PulsingGlow(diameter: glowDiameter, color: color)
        } else if breathes {
            Circle()
                .fill(color)
                .frame(width: glowDiameter, height: glowDiameter)
                .shadow(color: color.opacity(0.5), radius: 5)
        }
    }
}

private struct PulsingGlow: View {
    private static let shadowMargin: CGFloat = 12

    let diameter: CGFloat
    let color: Color
    @State private var isHigh = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: diameter, height: diameter)
            .shadow(color: color, radius: 5)
            // Keep the shadow inside the offscreen texture before rasterizing so the blur is not clipped.
            .padding(Self.shadowMargin)
            .drawingGroup()
            .padding(-Self.shadowMargin)
            .opacity(isHigh ? 0.70 : 0.35)
            .onAppear {
                isHigh = false
                withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                    isHigh = true
                }
            }
    }
}

/// Buttons on a screen surface.
struct ScreenButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, icon }

    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        ScreenButtonBody(configuration: configuration, kind: kind)
    }
}

private struct ScreenButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: ScreenButtonStyle.Kind
    @State private var isHovering = false
    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.callout.weight(kind == .primary ? .semibold : .medium))
            .foregroundStyle(foreground)
            .padding(.vertical, kind == .icon ? 2 : 4)
            .padding(.horizontal, kind == .icon ? 4 : 10)
            .background(fill, in: shape)
            .overlay { if isFocused { shape.strokeBorder(BrandColor.Screen.accent, lineWidth: 2) } }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(shape)
            .onHover { isHovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: BrandColor.Screen.accentInk
        case .secondary: BrandColor.Screen.ink
        case .icon: isHovering ? BrandColor.Screen.ink : BrandColor.Screen.muted
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: BrandColor.Screen.accent.opacity(configuration.isPressed ? 0.8 : 1)
        case .secondary: .white.opacity(configuration.isPressed ? 0.22 : isHovering ? 0.16 : 0.10)
        case .icon: .clear
        }
    }
}
