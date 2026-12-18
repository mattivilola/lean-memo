// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// How the person sees that a call is recorded: the banner, the menu-bar icon and the chip, and the two ways to stop.
/// The pictures are the real views at reduced size.
struct VisibilityStep: View {
    private static let meter = LiveMeter(elapsed: 754)
    private static let noActions = RecordingIndicatorActions(
        stop: {}, pause: {}, resume: {}, toggleMicrophoneMute: {}, takeScreenshot: {},
        toggleAutomaticScreenshots: {})
    private static let noBannerActions = BannerActions(skip: {}, recordNow: {}, neverRecord: {}, copyConsentLine: {}, close: {})
    @Environment(\.holdsIllustrationsStill) private var holdsStill
    @State private var isWindowVisible = false
    private let powerMonitor = PowerMonitor.shared
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .center) {
            VStack(alignment: .leading, spacing: 30) {
                row(caption: t("welcome.visibility.banner")) { banner }
                row(caption: t("welcome.visibility.icon")) {
                    HStack(spacing: 14) {
                        MenuBarStrip {
                            MenuBarIconView(kind: .idle)
                            MenuBarIconView(kind: .detected)
                            MenuBarIconView(kind: .recording)
                        }
                        Miniature(scale: 0.9, trim: ScreenSurface.margin) {
                            RecordingIndicatorView(state: .recording, meter: Self.meter, actions: Self.noActions)
                        }
                    }
                }
                row(caption: t("welcome.visibility.controls")) {
                    MenuBarStrip {
                        MenuBarIconView(kind: .paused)
                        MenuBarIconView(kind: .muted)
                    }
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 12)
        }
    }

    /// The banner counts down from 5 again and again, so that it looks as it does when a call is detected.
    @ViewBuilder private var banner: some View {
        Group {
            if holdsStill || !isWindowVisible || powerMonitor.isLowPowerModeEnabled {
                bannerPicture(deadline: .now.addingTimeInterval(3.5))
                    .environment(\.holdsIllustrationsStill, true)
            } else {
                TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 5)) { context in
                    bannerPicture(deadline: context.date.addingTimeInterval(5))
                }
            }
        }
        .onWindowVisibilityChange { isWindowVisible = $0 }
    }

    private func bannerPicture(deadline: Date) -> some View {
        Miniature(scale: 0.68, trim: ScreenSurface.margin) {
            BannerView(
                state: .countdown(app: "Zoom", deadline: deadline), actions: Self.noBannerActions, animatesAppearance: false, announces: false)
        }
    }

    private func row(caption: String, @ViewBuilder picture: () -> some View) -> some View {
        HStack(spacing: 28) {
            picture()
                .frame(width: 290, alignment: .leading)
            Text(caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
