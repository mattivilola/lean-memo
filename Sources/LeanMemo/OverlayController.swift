// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import SwiftUI

/// A borderless panel that floats over every Space without taking focus from the app in front.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The transparent margin may extend under the menu bar so that the surface sits where it is placed.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init<Content: View>(rootView: Content) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = .preferredContentSize
        contentViewController = host
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
    }
}

private struct BannerHost: View {
    let coordinator: CaptureCoordinator
    let actions: BannerActions
    let artwork: BrandArtwork?

    var body: some View {
        Group {
            switch coordinator.banner {
            case .countdown(let meeting, let deadline):
                BannerView(state: .countdown(app: meeting.appName, deadline: deadline), actions: actions)
            case .recordingStarted(let meeting):
                BannerView(state: .recordingStarted(app: meeting.appName), actions: actions)
            case nil:
                EmptyView()
            }
        }
        .environment(\.brandArtwork, artwork)
    }
}

private struct IndicatorHost: View {
    let coordinator: CaptureCoordinator
    let meter: LiveMeter
    let actions: RecordingIndicatorActions
    let artwork: BrandArtwork?

    var body: some View {
        RecordingIndicatorView(state: state, meter: meter, actions: actions)
            .environment(\.brandArtwork, artwork)
    }

    private var state: RecordingIndicatorState {
        switch coordinator.phase {
        case .paused: .paused
        case .recording(let capture) where capture.isMicMuted: .muted
        default: .recording
        }
    }
}

/// The detection panel and the recording indicator panel, stacked at the top right below the menu bar.
@MainActor
final class OverlayController {
    private static let margin: CGFloat = 12
    private static let startedBannerDuration: Duration = .seconds(6)

    private let coordinator: CaptureCoordinator
    private let settings: AppSettings
    private let meterDriver: MeterDriver
    private let isStatusItemOnScreen: () -> Bool
    private let bannerPanel: FloatingPanel
    private let indicatorPanel: FloatingPanel
    private var autoHideTask: Task<Void, Never>?
    private var resizeObservers: [any NSObjectProtocol] = []
    private var lastSizes: [ObjectIdentifier: NSSize] = [:]

    init(
        coordinator: CaptureCoordinator, settings: AppSettings, commands: AppCommands, meterDriver: MeterDriver,
        artwork: BrandArtwork?, isStatusItemOnScreen: @escaping () -> Bool
    ) {
        self.coordinator = coordinator
        self.settings = settings
        self.meterDriver = meterDriver
        self.isStatusItemOnScreen = isStatusItemOnScreen
        bannerPanel = FloatingPanel(rootView: BannerHost(coordinator: coordinator, actions: commands.bannerActions, artwork: artwork))
        indicatorPanel = FloatingPanel(
            rootView: IndicatorHost(coordinator: coordinator, meter: meterDriver.meter, actions: commands.indicatorActions, artwork: artwork))
        for panel in [bannerPanel, indicatorPanel] {
            resizeObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak self, weak panel] _ in
                MainActor.assumeIsolated {
                    guard let self, let panel, self.lastSizes[ObjectIdentifier(panel)] != panel.frame.size else { return }
                    self.layout()
                }
            })
        }
        observeChanges(of: { [coordinator] in (coordinator.banner, coordinator.phase) }, apply: { [weak self] _ in self?.update() })
    }

    isolated deinit {
        for observer in resizeObservers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Re-evaluates what is shown; the status item calls this when it appears on or leaves the screen.
    func update() {
        updateBanner()
        updateIndicator()
        layout()
    }

    private func updateBanner() {
        autoHideTask?.cancel()
        autoHideTask = nil
        guard let banner = coordinator.banner else {
            hide(bannerPanel)
            return
        }
        show(bannerPanel)
        if case .recordingStarted = banner {
            autoHideTask = Task { [coordinator] in
                try? await Task.sleep(for: Self.startedBannerDuration)
                guard !Task.isCancelled else { return }
                coordinator.bannerDismissed()
            }
        }
    }

    private func updateIndicator() {
        let isActive: Bool
        switch coordinator.phase {
        case .recording, .paused: isActive = true
        default: isActive = false
        }
        let isShown: Bool
        switch settings.recordingPill {
        case .always: isShown = isActive
        case .never: isShown = false
        case .automatic: isShown = isActive && !isStatusItemOnScreen()
        }
        meterDriver.setVisible(isShown, for: .indicator)
        if isShown { show(indicatorPanel) } else { hide(indicatorPanel) }
    }

    // MARK: Showing and placing

    private func show(_ panel: FloatingPanel) {
        guard !panel.isVisible else { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        layout()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 1
        }
    }

    private func hide(_ panel: FloatingPanel) {
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                if panel.alphaValue == 0 { panel.orderOut(nil) }
            }
        }
    }

    /// Stacks the visible surfaces from the top right of the screen that has the menu bar.
    /// Each panel is larger than its surface by the shadow margin, which the placement accounts for.
    private func layout() {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let inset = ScreenSurface.margin
        var top = area.maxY - Self.margin
        for panel in [indicatorPanel, bannerPanel] where panel.isVisible {
            let size = panel.frame.size
            lastSizes[ObjectIdentifier(panel)] = size
            let origin = NSPoint(x: area.maxX - Self.margin - size.width + inset, y: top + inset - size.height)
            if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            top = origin.y + inset - 8
        }
    }
}
