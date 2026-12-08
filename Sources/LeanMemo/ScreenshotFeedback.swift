// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import SwiftUI

private struct ScreenshotNoticeHost: View {
    let state: ScreenshotNoticeState
    let actions: ScreenshotNoticeActions
    let artwork: BrandArtwork?

    var body: some View {
        ScreenshotNoticeView(state: state, actions: actions)
            .environment(\.brandArtwork, artwork)
    }
}

/// What the person sees when a screenshot is taken: a flash over the captured display, then a notice at the top right
/// that goes away after a few seconds, or when the pointer leaves it.
@MainActor
final class ScreenshotFeedback {
    private static let margin: CGFloat = 12
    private static let noticeDuration: Duration = .seconds(4)
    private static let flashOpacity: CGFloat = 0.35
    private static let flashDuration: TimeInterval = 0.25

    private let commands: AppCommands
    private let artwork: BrandArtwork?
    private let freeTop: (NSScreen) -> CGFloat
    private var noticePanel: FloatingPanel?
    private var dismissTask: Task<Void, Never>?

    /// `freeTop` gives the top edge on a screen below whatever other panels are stacked there.
    init(commands: AppCommands, artwork: BrandArtwork?, freeTop: @escaping (NSScreen) -> CGFloat) {
        self.commands = commands
        self.artwork = artwork
        self.freeTop = freeTop
    }

    func handle(_ event: ScreenshotEvent) {
        switch event {
        case .flash(let displayID):
            flash(Self.screen(displayID))
        case .saved(let screenshot, let sessionTitle, let image):
            present(ScreenshotNoticeState(kind: .saved, thumbnail: image, sessionTitle: sessionTitle), screenshot: screenshot)
        case .paused:
            present(ScreenshotNoticeState(kind: .paused))
        case .permissionNeeded:
            present(ScreenshotNoticeState(kind: .permissionNeeded))
        case .failed:
            present(ScreenshotNoticeState(kind: .failed))
        }
    }

    // MARK: Flash

    private func flash(_ screen: NSScreen?) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let screen else { return }
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .white
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.animationBehavior = .none
        window.setFrame(screen.frame, display: false)
        window.alphaValue = Self.flashOpacity
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.flashDuration
            window.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { window.orderOut(nil) }
        }
    }

    // MARK: Notice

    private func present(_ state: ScreenshotNoticeState, screenshot: Screenshot? = nil) {
        hideNotice(animated: false)
        guard let screen = Self.screenUnderPointer() else { return }
        let actions = ScreenshotNoticeActions(
            showInFinder: { [commands] in
                if let screenshot { commands.showInFinder(screenshot: screenshot) }
            },
            delete: { [weak self, commands] in
                if let id = screenshot?.id { commands.deleteScreenshot(id: id) }
                self?.hideNotice(animated: true)
            },
            openSystemSettings: { [weak self, commands] in
                commands.openScreenRecordingSettings()
                self?.hideNotice(animated: true)
            },
            hoverChanged: { [weak self] in self?.hoverChanged($0) },
            dismiss: { [weak self] in self?.hideNotice(animated: true) })
        let panel = FloatingPanel(rootView: ScreenshotNoticeHost(state: state, actions: actions, artwork: artwork))
        guard let size = panel.contentViewController?.view.fittingSize else { return }
        let inset = ScreenSurface.margin
        let left = screen.visibleFrame.maxX - Self.margin - ScreenshotNoticeView.surfaceWidth
        panel.setFrame(NSRect(x: left - inset, y: freeTop(screen) + inset - size.height, width: size.width, height: size.height), display: false)
        noticePanel = panel
        panel.orderFrontRegardless()
        scheduleHide()
    }

    private func hoverChanged(_ isHovering: Bool) {
        if isHovering {
            dismissTask?.cancel()
            dismissTask = nil
        } else {
            scheduleHide()
        }
    }

    private func scheduleHide() {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: Self.noticeDuration)
            guard !Task.isCancelled else { return }
            self?.hideNotice(animated: true)
        }
    }

    private func hideNotice(animated: Bool) {
        dismissTask?.cancel()
        dismissTask = nil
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

    // MARK: Screens

    private static func screen(_ displayID: UInt32) -> NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID }
    }

    private static func screenUnderPointer() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.screens.first
    }
}
