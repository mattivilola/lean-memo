// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import Observation
import SwiftUI

/// Tracks macOS Low Power Mode via `NSProcessInfoPowerStateDidChange` without polling.
@MainActor @Observable
final class PowerMonitor {
    static let shared = PowerMonitor()

    private(set) var isLowPowerModeEnabled: Bool

    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    private init() {
        isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        observer = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

/// Decides whether a continuous badge pulse or countdown animation should run.
enum AnimationActivityPolicy {
    static func shouldPulseBadge(
        breathes: Bool, reduceMotion: Bool, holdsStill: Bool, lowPowerMode: Bool, windowVisible: Bool
    ) -> Bool {
        breathes && !reduceMotion && !holdsStill && !lowPowerMode && windowVisible
    }

    static func shouldPauseTimeline(holdsStill: Bool, windowVisible: Bool) -> Bool {
        holdsStill || !windowVisible
    }
}

/// Reports whether the hosting `NSWindow` is currently visible, un-miniaturized, and not occluded.
struct WindowVisibilityObserver: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onChange = onChange
        view.evaluate()
    }

    @MainActor
    final class ObserverView: NSView {
        var onChange: (@MainActor (Bool) -> Void)?
        private var observers: [any NSObjectProtocol] = []
        private var visibilityObservation: NSKeyValueObservation?
        private var lastVisible: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            clearObservers()
            if let window {
                let center = NotificationCenter.default
                let names: [Notification.Name] = [
                    NSWindow.didChangeOcclusionStateNotification,
                    NSWindow.didMiniaturizeNotification,
                    NSWindow.didDeminiaturizeNotification,
                ]
                for name in names {
                    observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.evaluate() }
                    })
                }
                observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report(false) }
                })
                visibilityObservation = window.observe(\.isVisible, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.evaluate() }
                }
            }
            evaluate()
        }

        func evaluate() {
            let visible: Bool
            if let window {
                visible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
            } else {
                visible = false
            }
            report(visible)
        }

        private func report(_ visible: Bool) {
            guard visible != lastVisible else { return }
            lastVisible = visible
            // Defer state updates out of layout/updateNSView passes so SwiftUI never mutates state during view evaluation.
            Task { @MainActor [weak self] in
                guard let self, let current = self.lastVisible else { return }
                self.onChange?(current)
            }
        }

        private func clearObservers() {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers.removeAll()
            visibilityObservation?.invalidate()
            visibilityObservation = nil
        }

        isolated deinit {
            clearObservers()
        }
    }
}

extension View {
    /// Observes whether this view's hosting `NSWindow` is visible and un-occluded.
    func onWindowVisibilityChange(_ action: @escaping @MainActor (Bool) -> Void) -> some View {
        background {
            WindowVisibilityObserver(onChange: action)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
