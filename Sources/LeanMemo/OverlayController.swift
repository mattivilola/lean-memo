// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import Observation
import SwiftUI

/// A borderless panel that floats over every Space without taking focus from the app in front.
final class FloatingPanel: NSPanel {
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

private struct NoticeHost: View {
    let state: LaunchNoticeState
    let dismiss: () -> Void
    let artwork: BrandArtwork?

    var body: some View {
        LaunchNoticeView(state: state, dismiss: dismiss)
            .environment(\.brandArtwork, artwork)
    }
}

@MainActor @Observable
final class IndicatorPresentation {
    var isPresented = false
}

struct IndicatorHost: View {
    let coordinator: CaptureCoordinator
    let presentation: IndicatorPresentation
    let model: SettingsModel
    let automaticScreenshots: AutomaticScreenshots
    let meter: LiveMeter
    let actions: RecordingIndicatorActions
    let artwork: BrandArtwork?

    var body: some View {
        Group {
            if let state = Self.state(for: coordinator.phase, isPresented: presentation.isPresented) {
                RecordingIndicatorView(state: state, meter: meter, actions: actions, automaticScreenshots: model.automaticScreenshotsStatus(automaticScreenshots))
            } else {
                EmptyView()
            }
        }
        .environment(\.brandArtwork, artwork)
    }

    static func state(for phase: CapturePhase, isPresented: Bool) -> RecordingIndicatorState? {
        guard isPresented else { return nil }
        switch phase {
        case .paused: return .paused
        case .recording(let capture) where capture.isMicMuted: return .muted
        case .recording: return .recording
        default: return nil
        }
    }
}

/// The detection panel, the recording indicator panel and the launch notice. The first two are stacked at the top right below the menu bar.
@MainActor
final class OverlayController {
    private static let margin: CGFloat = 12
    private static let startedBannerDuration: Duration = .seconds(6)
    private static let noticeDelay: Duration = .milliseconds(400)
    private static let noticeDuration: Duration = .milliseconds(2500)
    private static let noticeGap: CGFloat = 8

    private let coordinator: CaptureCoordinator
    private let settings: AppSettings
    private let meterDriver: MeterDriver
    private let isStatusItemOnScreen: () -> Bool
    private let artwork: BrandArtwork?
    private var noticePanel: FloatingPanel?
    private var noticeTask: Task<Void, Never>?
    private let bannerPanel: FloatingPanel
    private let indicatorPanel: FloatingPanel
    private let indicatorPresentation = IndicatorPresentation()
    private var autoHideTask: Task<Void, Never>?
    private var resizeObservers: [any NSObjectProtocol] = []
    private var lastSizes: [ObjectIdentifier: NSSize] = [:]

    init(
        coordinator: CaptureCoordinator, settings: AppSettings, model: SettingsModel, automaticScreenshots: AutomaticScreenshots,
        commands: AppCommands, meterDriver: MeterDriver, artwork: BrandArtwork?, isStatusItemOnScreen: @escaping () -> Bool
    ) {
        self.coordinator = coordinator
        self.settings = settings
        self.meterDriver = meterDriver
        self.isStatusItemOnScreen = isStatusItemOnScreen
        self.artwork = artwork
        bannerPanel = FloatingPanel(rootView: BannerHost(coordinator: coordinator, actions: commands.bannerActions, artwork: artwork))
        indicatorPanel = FloatingPanel(
            rootView: IndicatorHost(
                coordinator: coordinator, presentation: indicatorPresentation, model: model, automaticScreenshots: automaticScreenshots,
                meter: meterDriver.meter, actions: commands.indicatorActions, artwork: artwork))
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

    /// Only the indicator depends on the settings; the banner's own timers are left alone.
    func settingsChanged() {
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
        hideNotice(animated: false)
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
        if isShown {
            indicatorPresentation.isPresented = true
            show(indicatorPanel)
        } else {
            hide(indicatorPanel) { [indicatorPresentation] in
                indicatorPresentation.isPresented = false
            }
        }
    }

    // MARK: Launch notice

    /// Shows the notice once, shortly after launch. `statusItemFrame` is the status item's frame on screen.
    func showLaunchNotice(isEnabled: Bool, statusItemFrame: @escaping () -> NSRect?) {
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: Self.noticeDelay)
            guard !Task.isCancelled, let self, coordinator.banner == nil else { return }
            presentNotice(isEnabled: isEnabled, iconFrame: isStatusItemOnScreen() ? statusItemFrame() : nil)
            try? await Task.sleep(for: Self.noticeDuration)
            guard !Task.isCancelled else { return }
            hideNotice(animated: true)
        }
    }

    private func presentNotice(isEnabled: Bool, iconFrame: NSRect?) {
        let width = LaunchNoticeView.surfaceWidth
        let inset = ScreenSurface.margin
        let screen = (iconFrame.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } } ?? NSScreen.screens.first)
        guard let screen else { return }
        var state = LaunchNoticeState(isEnabled: isEnabled, showsPointer: iconFrame != nil)
        var surfaceLeft = screen.visibleFrame.maxX - Self.margin - width
        var top = screen.visibleFrame.maxY - Self.margin
        if let iconFrame {
            let bounds = screen.frame
            surfaceLeft = min(max(iconFrame.midX - width / 2, bounds.minX + Self.margin), bounds.maxX - Self.margin - width)
            state.pointerOffset = iconFrame.midX - (surfaceLeft + width / 2)
            top = iconFrame.minY - Self.noticeGap
        }
        let panel = FloatingPanel(rootView: NoticeHost(state: state, dismiss: { [weak self] in self?.hideNotice(animated: true) }, artwork: artwork))
        guard let size = panel.contentViewController?.view.fittingSize else { return }
        panel.setFrame(NSRect(x: surfaceLeft - inset, y: top + inset - size.height, width: size.width, height: size.height), display: false)
        noticePanel = panel
        panel.orderFrontRegardless()
    }

    private func hideNotice(animated: Bool) {
        noticeTask?.cancel()
        noticeTask = nil
        guard let panel = noticePanel else { return }
        noticePanel = nil
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }

    // MARK: Showing and placing

    /// The top edge below the panels that are stacked at the top right of `screen`; other notices place themselves under it.
    func freeTop(on screen: NSScreen) -> CGFloat {
        let top = screen.visibleFrame.maxY - Self.margin
        guard screen == NSScreen.screens.first else { return top }
        return [indicatorPanel, bannerPanel].filter(\.isVisible).map { $0.frame.minY + ScreenSurface.margin - Self.noticeGap }.min() ?? top
    }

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

    private func hide(_ panel: FloatingPanel, afterFade: (@MainActor () -> Void)? = nil) {
        guard panel.isVisible else {
            afterFade?()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                if panel.alphaValue == 0 {
                    panel.orderOut(nil)
                    afterFade?()
                }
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
