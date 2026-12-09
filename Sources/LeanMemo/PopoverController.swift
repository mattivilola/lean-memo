// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import Observation
import SwiftUI

/// Today's sessions, kept current only while the popover is open.
@MainActor @Observable
final class TodaySessions {
    private(set) var sessions: [Session] = []
    @ObservationIgnored private var store: SessionStore?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let transcription: TranscriptionService

    init(store: SessionStore?, transcription: TranscriptionService) {
        self.store = store
        self.transcription = transcription
    }

    /// The sessions as rows, with the progress of the transcript that is running.
    var rows: [SessionRowState] {
        let running = transcription.state.running
        return sessions.compactMap { session in
            SessionRowState(session, progress: running?.sessionID == session.id ? running?.fraction : nil)
        }
    }

    /// Follows the library; a running observation moves to the new store.
    func setStore(_ store: SessionStore?) {
        let isRunning = task != nil
        stop()
        self.store = store
        sessions = []
        if isRunning { start() }
    }

    func start() {
        task?.cancel()
        guard let store else { return }
        let calendar = Calendar.current
        sessions = (try? store.sessions(onDayContaining: .now, calendar: calendar)) ?? []
        task = Task { [weak self] in
            do {
                for try await sessions in store.observeSessions(onDayContaining: .now, calendar: calendar) {
                    self?.sessions = sessions
                }
            } catch {
                AppLog.app.error("observing today's sessions failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

private struct PopoverHost: View {
    let coordinator: CaptureCoordinator
    let today: TodaySessions
    let transcription: TranscriptionService
    let model: SettingsModel
    let automaticScreenshots: AutomaticScreenshots
    let updates: Updates
    let meter: LiveMeter
    let actions: PopoverActions
    let artwork: BrandArtwork?

    var body: some View {
        PopoverView(state: state, actions: actions, meter: meter)
            .environment(\.brandArtwork, artwork)
    }

    private var state: PopoverState {
        let status: PopoverState.Status
        switch coordinator.phase {
        case .disabled: status = .disabled
        case .idle: status = coordinator.recordingAllowed ? .idle(autoRecord: model.autoRecordMeetings) : .unlicensed
        case .countdown(let meeting, _): status = .detected(app: meeting.appName)
        case .recording(let capture): status = .recording(app: capture.origin.appName, isMicrophoneMuted: capture.isMicMuted)
        case .paused: status = .paused
        }
        var callEnded = false
        switch coordinator.phase {
        case .recording(let capture), .paused(let capture): callEnded = capture.graceDeadline != nil
        default: break
        }
        var liveCall: String?
        if case .idle = coordinator.phase, coordinator.recordingAllowed { liveCall = coordinator.liveMeeting?.appName }
        return PopoverState(
            status: status, liveCall: liveCall, callEnded: callEnded, attention: AttentionItem.allCases.filter(coordinator.attention.contains),
            sessions: today.rows, shortcuts: model.popoverShortcuts, needsSpeechModel: transcription.needsSpeechModel,
            updates: UpdateStatus(canCheck: updates.isAvailable, availableVersion: updates.availableVersion),
            automaticScreenshots: model.automaticScreenshotsStatus(automaticScreenshots))
    }
}

private extension SessionOrigin {
    var appName: String? {
        switch self {
        case .meeting(let meeting): meeting.appName
        case .note: nil
        }
    }
}

@MainActor
final class PopoverController: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let today: TodaySessions
    private let meterDriver: MeterDriver

    init(
        coordinator: CaptureCoordinator, store: SessionStore?, model: SettingsModel, automaticScreenshots: AutomaticScreenshots,
        transcription: TranscriptionService, updates: Updates, meterDriver: MeterDriver, artwork: BrandArtwork?, actions: PopoverActions
    ) {
        today = TodaySessions(store: store, transcription: transcription)
        self.meterDriver = meterDriver
        super.init()
        // The notice appears where the popover is, so the popover steps aside for a screenshot.
        var actions = actions
        let takeScreenshot = actions.takeScreenshot
        actions.takeScreenshot = { [weak self] in
            self?.popover.performClose(nil)
            takeScreenshot()
        }
        let host = NSHostingController(
            rootView: PopoverHost(
                coordinator: coordinator, today: today, transcription: transcription, model: model, automaticScreenshots: automaticScreenshots,
                updates: updates,
                meter: meterDriver.meter, actions: actions, artwork: artwork))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self
    }

    func setStore(_ store: SessionStore?) {
        today.setStore(store)
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            today.start()
            meterDriver.setVisible(true, for: .popover)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate()
        }
    }

    func close() {
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        today.stop()
        meterDriver.setVisible(false, for: .popover)
    }
}
