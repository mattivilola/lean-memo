// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Observation

public protocol CaptureRecording: AnyObject, Sendable {
    func requestMicrophoneAccess() async -> Bool
    func start(writingTo url: URL) async throws
    func pause() async
    func resume() async
    func setMicMuted(_ muted: Bool) async
    /// Returns the duration of the written file.
    func stop() async throws -> TimeInterval
}

public protocol CaptureScheduling: AnyObject {
    @MainActor func schedule(_ id: CaptureTimerID, at date: Date, fire: @escaping @MainActor () -> Void)
    @MainActor func cancel(_ id: CaptureTimerID)
}

public enum CaptureTimerID: Hashable, Sendable { case countdown, grace, detectorRecheck }

public enum BannerState: Equatable, Sendable {
    case countdown(MeetingCandidate, deadline: Date)
    case recordingStarted(MeetingCandidate)
}

/// What happens to the recording that is running, for whatever works with it while it runs.
public enum RecordingLifecycle: Sendable {
    /// The recorder is running; the session carries the title it was created with.
    case started(Session)
    case paused, resumed
    /// The recording is over, finished or failed.
    case ended
}

public enum AttentionItem: Hashable, Sendable, CaseIterable {
    case microphonePermission, systemAudioSilent, recordingFailed, storageUnavailable, diskSpaceLow, screenRecordingPermission
}

/// Owns the capture state machine and the meeting detector, and is the only place that executes capture effects.
@MainActor @Observable
public final class CaptureCoordinator {
    public static let minimumFreeBytes: Int64 = 200 * 1_024 * 1_024
    public static let audioFileName = "audio.m4a"

    public private(set) var phase: CapturePhase
    public private(set) var liveMeeting: MeetingCandidate?
    public private(set) var banner: BannerState?
    public private(set) var attention: Set<AttentionItem> = []

    /// Whether the licence lets the app record. When it is false the app starts no recording and shows no detection
    /// banner; a recording that is already running is never interrupted.
    public private(set) var recordingAllowed: Bool

    public var indicator: IndicatorState {
        if !recordingAllowed, phase == .idle { return .disabled }
        return .indicator(for: phase, needsAttention: !attention.isEmpty, isProcessing: isProcessing)
    }

    /// True while a recording is being turned into a transcript; the status item then shows it when nothing else is going on.
    public private(set) var isProcessing = false

    public var activeSession: Session? { run?.session }

    /// Called as the recording starts, pauses, resumes and ends.
    public var onRecordingChange: @MainActor (RecordingLifecycle) -> Void = { _ in }

    private struct Run {
        var session: Session
        var generation: Int
    }

    private var store: SessionStore?
    private let settings: AppSettings
    private let recorder: any CaptureRecording
    private let scheduler: any CaptureScheduling
    private let now: @MainActor () -> Date
    private let calendar: Calendar
    private let ownBundleID: String
    private let noteTitle: String
    private let freeSpace: (URL) -> Int64?
    private let fileManager: FileManager

    @ObservationIgnored private var machine: CaptureStateMachine
    @ObservationIgnored private var detector: MeetingDetector
    @ObservationIgnored private var micClients: Set<AudioClient> = []
    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var chain: Task<Void, Never>?

    /// A nil `store` means the storage location could not be opened; recording is then refused.
    public init(
        store: SessionStore?,
        settings: AppSettings,
        recorder: any CaptureRecording,
        scheduler: any CaptureScheduling,
        now: @escaping @MainActor () -> Date,
        calendar: Calendar,
        ownBundleID: String,
        noteTitle: String,
        freeSpace: @escaping (URL) -> Int64?,
        recordingAllowed: Bool = true,
        catalog: MeetingAppCatalog = .standard,
        fileManager: FileManager = .default
    ) {
        self.store = store
        self.settings = settings
        self.recorder = recorder
        self.scheduler = scheduler
        self.now = now
        self.calendar = calendar
        self.ownBundleID = ownBundleID
        self.noteTitle = noteTitle
        self.freeSpace = freeSpace
        self.fileManager = fileManager
        self.recordingAllowed = recordingAllowed
        machine = CaptureStateMachine(isEnabled: settings.isEnabled)
        detector = MeetingDetector(catalog: catalog)
        phase = machine.phase
    }

    // MARK: Inputs

    /// Call once at launch.
    public func start() {
        libraryChanged()
        settingsChanged()
    }

    /// Switches to another library, or to none when the storage location is unavailable. Call it only while no
    /// recording is running; the app closes the previous library after this returns.
    public func setStore(_ store: SessionStore?) {
        self.store = store
        libraryChanged()
    }

    public func send(_ event: CaptureEvent) {
        if case .setEnabled(let enabled) = event, settings.isEnabled != enabled { settings.isEnabled = enabled }
        if !recordingAllowed {
            switch event {
            case .startNote, .recordLiveMeeting:
                AppLog.app.info("recording is not allowed, ignoring a request to start")
                return
            case .meetingStarted:
                AppLog.app.info("meeting detected, recording is not allowed")
            default:
                break
            }
        }
        apply(machine.handle(event, autoRecord: settings.autoRecordMeetings && recordingAllowed, now: now()))
    }

    /// Call whenever the licence changes. Becoming allowed takes effect at once: a call that is already live is offered
    /// like one that starts now. Becoming not allowed cancels a countdown, but never touches a recording that is running.
    public func setRecordingAllowed(_ allowed: Bool) {
        guard allowed != recordingAllowed else { return }
        recordingAllowed = allowed
        AppLog.app.info("recording is \(allowed ? "allowed" : "not allowed", privacy: .public)")
        if allowed {
            if phase == .idle, let meeting = liveMeeting { send(.meetingStarted(meeting)) }
        } else if case .countdown = phase {
            send(.skip)
        }
    }

    public func micClientsChanged(_ clients: Set<AudioClient>) {
        micClients = clients
        evaluateDetector()
    }

    public func recorderFailed() {
        send(.recorderFailed)
    }

    public func systemAudioSilent(_ silent: Bool) {
        if silent {
            guard run != nil else { return }
            attention.insert(.systemAudioSilent)
        } else {
            attention.remove(.systemAudioSilent)
        }
    }

    /// Re-reads the settings the coordinator depends on: whether Lean Memo is on and which apps are ignored.
    public func settingsChanged() {
        if settings.isEnabled != (phase != .disabled) {
            send(.setEnabled(settings.isEnabled))
        }
        evaluateDetector()
    }

    public func setProcessing(_ isProcessing: Bool) {
        self.isProcessing = isProcessing
    }

    public func dismiss(_ item: AttentionItem) {
        attention.remove(item)
    }

    /// Raises or clears an item that does not come from the capture flow, such as the missing Screen Recording permission.
    public func setAttention(_ item: AttentionItem, isRaised: Bool) {
        if isRaised { attention.insert(item) } else { attention.remove(item) }
    }

    public func bannerDismissed() {
        if case .recordingStarted = banner { banner = nil }
    }

    private func libraryChanged() {
        guard let store else {
            attention.insert(.storageUnavailable)
            return
        }
        attention.remove(.storageUnavailable)
        do {
            let recovered = try store.markInterruptedSessions(endedAt: now())
            if !recovered.isEmpty { AppLog.app.info("marked \(recovered.count, privacy: .public) unfinished recordings as interrupted") }
        } catch {
            AppLog.app.error("crash recovery failed: \(String(describing: error), privacy: .public)")
        }
        runRetention()
    }

    public func runRetention() {
        guard let store else { return }
        do {
            let expired = RetentionPolicy.sessionsWithExpiredAudio(try store.allSessions(), retention: settings.audioRetention, now: now())
            for session in expired {
                guard let id = session.id else { continue }
                try store.removeAudio(for: id)
            }
        } catch {
            AppLog.app.error("retention failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Resolves when every queued effect has run.
    public func idle() async {
        while let current = chain {
            await current.value
            if chain == current {
                chain = nil
            }
        }
    }

    // MARK: Detector

    private func evaluateDetector() {
        apply(detector.update(micClients: micClients, ownBundleID: ownBundleID, ignoredAppIDs: settings.disabledMeetingAppIDs, now: now()))
    }

    private func recheckDetector() {
        apply(detector.recheck(now: now()))
    }

    private func apply(_ output: MeetingDetector.Output) {
        for event in output.events {
            switch event {
            case .meetingStarted(let meeting): send(.meetingStarted(meeting))
            case .meetingEnded: send(.meetingEnded)
            }
        }
        if let date = output.recheckAt {
            scheduler.schedule(.detectorRecheck, at: date) { [weak self] in self?.recheckDetector() }
        } else {
            scheduler.cancel(.detectorRecheck)
        }
    }

    // MARK: Effects

    private func apply(_ effects: [CaptureEffect]) {
        let previousPhase = phase
        phase = machine.phase
        liveMeeting = machine.liveMeeting
        if phase != previousPhase { AppLog.app.info("capture phase \(self.phase.logName, privacy: .public)") }
        var startingMeeting: MeetingCandidate?
        for case .startRecording(.meeting(let meeting), _) in effects { startingMeeting = meeting }
        var reevaluateDetector = false
        for effect in effects {
            switch effect {
            case .showBanner(let meeting, let deadline):
                banner = .countdown(meeting, deadline: deadline)
            case .hideBanner:
                if let startingMeeting, case .countdown = banner {
                    banner = .recordingStarted(startingMeeting)
                } else {
                    banner = nil
                }
            case .schedule(let timer, let date):
                scheduler.schedule(timer.id, at: date) { [weak self] in self?.send(.timerFired(timer)) }
            case .cancel(let timer):
                scheduler.cancel(timer.id)
            case .excludeApp(let appID):
                settings.disabledMeetingAppIDs.insert(appID)
                reevaluateDetector = true
            case .startRecording(let origin, let startedAt):
                generation += 1
                let current = generation
                enqueue { await $0.startRecording(origin, startedAt: startedAt, generation: current) }
            case .stopRecording(let endedAt):
                if case .recordingStarted = banner { banner = nil }
                enqueue { await $0.stopRecording(endedAt: endedAt) }
            case .pauseRecording(let date):
                enqueue { await $0.pauseRecording(at: date) }
            case .resumeRecording(let date):
                enqueue { await $0.resumeRecording(at: date) }
            case .setMicMuted(let muted, let date):
                enqueue { await $0.setMicMuted(muted, at: date) }
            case .recordingFailed:
                enqueue { $0.recordingFailed() }
            }
        }
        if reevaluateDetector { evaluateDetector() }
    }

    private func enqueue(_ work: @escaping @MainActor (CaptureCoordinator) async -> Void) {
        let previous = chain
        chain = Task { [self] in
            await previous?.value
            await work(self)
        }
    }

    private func startRecording(_ origin: SessionOrigin, startedAt: Date, generation: Int) async {
        guard let store else { return failStart(.storageUnavailable, generation: generation) }
        let root = store.storage.root
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue, fileManager.isWritableFile(atPath: root.path) else {
            return failStart(.storageUnavailable, generation: generation)
        }
        if let free = freeSpace(root), free < Self.minimumFreeBytes {
            return failStart(.diskSpaceLow, generation: generation)
        }
        guard await recorder.requestMicrophoneAccess() else {
            return failStart(.microphonePermission, generation: generation)
        }
        var session: Session
        do {
            switch origin {
            case .meeting(let meeting):
                session = try store.createSession(kind: .meeting, appID: meeting.appID, appName: meeting.appName, title: meeting.appName, startedAt: startedAt, calendar: calendar)
            case .note:
                session = try store.createSession(kind: .note, appID: nil, appName: nil, title: noteTitle, startedAt: startedAt, calendar: calendar)
            }
        } catch {
            AppLog.app.error("could not create the session: \(String(describing: error), privacy: .public)")
            return failStart(.storageUnavailable, generation: generation)
        }
        var recorderStarted = false
        do {
            let file = store.storage.url(forRelativePath: session.folderPath).appending(path: Self.audioFileName)
            try await recorder.start(writingTo: file)
            recorderStarted = true
            if let id = session.id { try store.setAudioFile(Self.audioFileName, for: id) }
            session.audioFile = Self.audioFileName
        } catch {
            AppLog.app.error("could not start recording: \(String(describing: error), privacy: .public)")
            if recorderStarted { _ = try? await recorder.stop() }
            discard(session)
            return failStart(.recordingFailed, generation: generation)
        }
        run = Run(session: session, generation: generation)
        attention.subtract([.microphonePermission, .storageUnavailable, .diskSpaceLow, .recordingFailed])
        onRecordingChange(.started(session))
    }

    private func failStart(_ item: AttentionItem, generation: Int) {
        attention.insert(item)
        if case .recordingStarted = banner { banner = nil }
        guard self.generation == generation, machine.phase.isActiveRecording else { return }
        send(.recorderFailed)
    }

    private func discard(_ session: Session) {
        guard let id = session.id else { return }
        do {
            try store?.deleteSession(id: id)
        } catch {
            AppLog.app.error("could not remove the failed session: \(String(describing: error), privacy: .public)")
        }
    }

    private func stopRecording(endedAt: Date) async {
        guard let run else { return }
        do {
            let duration = try await recorder.stop()
            AppLog.app.info("recording stopped after \(Int(duration), privacy: .public) s")
        } catch {
            AppLog.app.error("stopping the recorder failed: \(String(describing: error), privacy: .public)")
        }
        self.run = nil
        onRecordingChange(.ended)
        attention.remove(.systemAudioSilent)
        guard let id = run.session.id else { return }
        do {
            try store?.finishSession(id: id, endedAt: endedAt)
        } catch {
            AppLog.app.error("could not finish the session: \(String(describing: error), privacy: .public)")
        }
    }

    private func pauseRecording(at date: Date) async {
        guard let run else { return }
        await recorder.pause()
        openMarker(.pause, in: run.session, at: date)
        onRecordingChange(.paused)
    }

    private func resumeRecording(at date: Date) async {
        guard let run else { return }
        await recorder.resume()
        closeMarker(.pause, in: run.session, at: date)
        onRecordingChange(.resumed)
    }

    private func setMicMuted(_ muted: Bool, at date: Date) async {
        guard let run else { return }
        await recorder.setMicMuted(muted)
        if muted {
            openMarker(.mute, in: run.session, at: date)
        } else {
            closeMarker(.mute, in: run.session, at: date)
        }
    }

    private func recordingFailed() {
        guard let run else { return }
        self.run = nil
        onRecordingChange(.ended)
        attention.remove(.systemAudioSilent)
        attention.insert(.recordingFailed)
        guard let id = run.session.id else { return }
        do {
            try store?.markInterrupted(id: id, endedAt: now())
        } catch {
            AppLog.app.error("could not mark the session interrupted: \(String(describing: error), privacy: .public)")
        }
    }

    private func openMarker(_ kind: SessionMarker.Kind, in session: Session, at date: Date) {
        guard let id = session.id else { return }
        do {
            try store?.openMarker(sessionID: id, kind: kind, startMs: offsetMs(of: date, in: session))
        } catch {
            AppLog.app.error("could not save a marker: \(String(describing: error), privacy: .public)")
        }
    }

    private func closeMarker(_ kind: SessionMarker.Kind, in session: Session, at date: Date) {
        guard let id = session.id else { return }
        do {
            try store?.closeMarker(sessionID: id, kind: kind, endMs: offsetMs(of: date, in: session))
        } catch {
            AppLog.app.error("could not save a marker: \(String(describing: error), privacy: .public)")
        }
    }

    private func offsetMs(of date: Date, in session: Session) -> Int {
        max(Int((date.timeIntervalSince(session.startedAt) * 1000).rounded()), 0)
    }
}

private extension CaptureTimer {
    var id: CaptureTimerID {
        switch self {
        case .countdown: .countdown
        case .grace: .grace
        }
    }
}

private extension CapturePhase {
    var logName: String {
        switch self {
        case .disabled: "disabled"
        case .idle: "idle"
        case .countdown: "countdown"
        case .recording: "recording"
        case .paused: "paused"
        }
    }
}

public extension CapturePhase {
    /// True while a recording is in progress, paused or not.
    var isActiveRecording: Bool {
        switch self {
        case .recording, .paused: true
        default: false
        }
    }
}
