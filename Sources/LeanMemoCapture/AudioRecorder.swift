// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import AVFoundation
import CoreAudio
import Foundation

/// Records the microphone (left channel) and everything the user hears except this app (right channel)
/// into one 24 kHz stereo AAC `.m4a`, one recording at a time.
@MainActor
public final class AudioRecorder {
    public enum Event: Equatable, Sendable {
        /// The recording stopped by itself. The file written so far is kept, finalised if possible.
        case failed(RecorderError)
        case systemAudioSilent(Bool)
    }

    private final class Recording {
        let state: CaptureState
        let writer: RecordingWriter
        var session: CaptureSession?
        var isSuspended = false
        var watchdog = SilenceWatchdog(isOtherProcessRendering: AudioRecorder.isOtherProcessRendering)
        var watchdogTask: Task<Void, Never>?
        var retryPolicy = RebuildRetryPolicy()
        var retryTask: Task<Void, Never>?

        init(state: CaptureState, writer: RecordingWriter, session: CaptureSession) {
            self.state = state
            self.writer = writer
            self.session = session
        }
    }

    private let onEvent: @MainActor (Event) -> Void
    private var recording: Recording?
    private let systemListeners = ListenerSet()
    private let sessionListeners = ListenerSet()
    private var workspaceObservers: [any NSObjectProtocol] = []

    public init(onEvent: @escaping @MainActor (Event) -> Void) {
        self.onEvent = onEvent
    }

    isolated deinit {
        if let recording {
            tearDown(recording)
            recording.writer.finish()
        }
    }

    public var isRecording: Bool { recording != nil }

    /// Latest peak per channel, 0 to 1, as written to the file.
    public var levels: (microphone: Float, system: Float) { recording?.state.levels ?? (0, 0) }

    /// File time written so far.
    public var elapsed: TimeInterval { recording?.writer.duration ?? 0 }

    /// True when access is already granted or the person grants it now.
    public nonisolated static func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    public func start(writingTo url: URL) async throws {
        guard recording == nil else { throw RecorderError.alreadyRecording }
        guard await Self.requestMicrophoneAccess() else { throw RecorderError.microphonePermissionDenied }
        // Nothing below suspends, so no second start can interleave.
        guard recording == nil else { throw RecorderError.alreadyRecording }
        guard let inputDevice = try? Devices.defaultInput(), inputDevice != .unknown else {
            throw RecorderError.noInputDevice
        }

        let state = CaptureState()
        let session = try CaptureSession(inputDevice: inputDevice, state: state)
        let writer: RecordingWriter
        do {
            writer = try RecordingWriter(
                url: url, ring: state.ring, inputRate: session.configuration.sampleRate
            ) { [weak self] error in
                Task { @MainActor in self?.writerFailed(error, of: state) }
            }
        } catch {
            session.stop()
            throw error
        }
        let created = Recording(state: state, writer: writer, session: session)
        do {
            try session.start()
        } catch {
            session.stop()
            writer.finish { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        recording = created
        installListeners()
        watch(session)
        startWatchdog(created)
        Log.capture.info("recording started, sample rate \(session.configuration.sampleRate, privacy: .public)")
    }

    public func pause() {
        guard let recording else { return }
        recording.state.isPaused = true
        recording.watchdog.interrupt()
    }

    public func resume() {
        recording?.state.isPaused = false
    }

    public func setMicMuted(_ muted: Bool) {
        recording?.state.isMuted = muted
    }

    public func stop() async throws -> RecordingSummary {
        guard let recording else { throw RecorderError.notRecording }
        self.recording = nil
        tearDown(recording)
        await recording.writer.finish()
        if let failure = recording.writer.currentFailure { throw failure }
        Log.capture.info("recording stopped")
        return RecordingSummary(
            duration: recording.writer.duration,
            droppedFrames: recording.state.ring.dropped + recording.writer.skipped)
    }

    // MARK: - Listeners

    private func installListeners() {
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            systemListeners.add(to: .system, propertyAddress(selector)) { [weak self] in
                self?.configurationMayHaveChanged()
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemWillSleep() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemDidWake() }
            },
        ]
    }

    private func watch(_ session: CaptureSession) {
        sessionListeners.add(to: session.aggregateID, propertyAddress(kAudioDevicePropertyNominalSampleRate)) {
            [weak self] in self?.configurationMayHaveChanged()
        }
        for stream in session.inputStreams {
            sessionListeners.add(to: stream, propertyAddress(kAudioStreamPropertyVirtualFormat)) {
                [weak self] in self?.configurationMayHaveChanged()
            }
        }
    }

    private func tearDown(_ recording: Recording) {
        recording.watchdogTask?.cancel()
        recording.retryTask?.cancel()
        recording.retryTask = nil
        systemListeners.removeAll()
        sessionListeners.removeAll()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers = []
        recording.session?.stop()
        recording.session = nil
    }

    // MARK: - Reacting to the system

    private func configurationMayHaveChanged() {
        guard let recording, !recording.isSuspended, let session = recording.session else { return }
        let defaultUID = (try? Devices.defaultInput()).flatMap { try? Devices.uid($0) }
        if defaultUID == session.configuration.inputUID, let live = try? session.liveConfiguration(),
            live == session.configuration
        {
            return
        }
        Log.capture.info("audio configuration changed, rebuilding")
        rebuild(recording)
    }

    private func systemWillSleep() {
        guard let recording else { return }
        Log.capture.info("system will sleep, capture suspended")
        recording.isSuspended = true
        recording.retryTask?.cancel()
        recording.retryTask = nil
        recording.retryPolicy.reset()
        sessionListeners.removeAll()
        recording.session?.stop()
        recording.session = nil
    }

    private func systemDidWake() {
        guard let recording, recording.isSuspended else { return }
        Log.capture.info("system woke, rebuilding capture")
        recording.isSuspended = false
        rebuild(recording)
    }

    /// Replaces the tap and the aggregate device, and the converter if the rate changed, keeping the file.
    /// While a retry is pending the next attempt reads the newest state, so no second rebuild starts.
    private func rebuild(_ recording: Recording) {
        guard recording.retryTask == nil else { return }
        attemptRebuild(recording)
    }

    private func attemptRebuild(_ recording: Recording) {
        sessionListeners.removeAll()
        recording.session?.stop()
        recording.session = nil
        do throws(RecorderError) {
            guard let inputDevice = try? Devices.defaultInput(), inputDevice != .unknown else { throw .noInputDevice }
            let session = try CaptureSession(inputDevice: inputDevice, state: recording.state)
            try recording.writer.reconfigure(inputRate: session.configuration.sampleRate)
            try session.start()
            recording.session = session
            recording.retryPolicy.reset()
            recording.watchdog.interrupt()
            watch(session)
            Log.capture.info("capture rebuilt, sample rate \(session.configuration.sampleRate, privacy: .public)")
        } catch {
            if case .writerFailed = error {
                fail(recording, with: error)
            } else if recording.retryPolicy.recordFailure() {
                Log.capture.info("rebuild failed, retrying: \(String(describing: error), privacy: .public)")
                scheduleRetry(recording)
            } else {
                fail(recording, with: error)
            }
        }
    }

    private func scheduleRetry(_ recording: Recording) {
        let delay = recording.retryPolicy.delay
        recording.retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.recording === recording else { return }
            recording.retryTask = nil
            attemptRebuild(recording)
        }
    }

    private func writerFailed(_ error: RecorderError, of state: CaptureState) {
        guard let recording, recording.state === state else { return }
        fail(recording, with: error)
    }

    private func fail(_ failed: Recording, with error: RecorderError) {
        guard recording === failed else { return }
        recording = nil
        tearDown(failed)
        Log.capture.error("recording failed: \(String(describing: error), privacy: .public)")
        Task {
            await failed.writer.finish()
            onEvent(.failed(error))
        }
    }

    // MARK: - Silent system audio

    private func startWatchdog(_ recording: Recording) {
        recording.watchdogTask = Task { [weak self, weak recording] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let recording, !Task.isCancelled else { return }
                watchdogTick(recording)
            }
        }
    }

    private func watchdogTick(_ recording: Recording) {
        let peak = recording.state.takeSystemPeak()
        guard !recording.state.isPaused, !recording.isSuspended, recording.session != nil else {
            recording.watchdog.interrupt()
            return
        }
        if let silent = recording.watchdog.observe(systemPeak: peak) {
            onEvent(.systemAudioSilent(silent))
        }
    }

    private nonisolated static func isOtherProcessRendering() -> Bool {
        let own = getpid()
        return ((try? AudioProcesses.objectIDs()) ?? []).contains { object in
            AudioProcesses.isRunningOutput(object) && AudioProcesses.pid(object).map { $0 != own } ?? false
        }
    }
}
