// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

private struct FakeRecorderError: Error {}

@MainActor
private final class FakeRecorder: CaptureRecording {
    private(set) var calls: [String] = []
    private(set) var isRunning = false
    var microphoneGranted = true
    /// Number of upcoming starts that throw.
    var failingStarts = 0
    var stopError: (any Error)?

    func requestMicrophoneAccess() async -> Bool { microphoneGranted }

    func start(writingTo url: URL) async throws {
        await Task.yield()
        if failingStarts > 0 {
            failingStarts -= 1
            throw FakeRecorderError()
        }
        calls.append("start")
        isRunning = true
        try Data("audio".utf8).write(to: url)
    }

    func pause() async { calls.append("pause") }
    func resume() async { calls.append("resume") }
    func setMicMuted(_ muted: Bool) async { calls.append(muted ? "mute" : "unmute") }

    func stop() async throws -> TimeInterval {
        await Task.yield()
        calls.append("stop")
        isRunning = false
        if let stopError { throw stopError }
        return 1
    }

    /// The recorder stops by itself, as it does when its writer fails.
    func failByItself() { isRunning = false }
}

@MainActor
private final class ManualScheduler: CaptureScheduling {
    private(set) var timers: [CaptureTimerID: (date: Date, fire: @MainActor () -> Void)] = [:]

    func schedule(_ id: CaptureTimerID, at date: Date, fire: @escaping @MainActor () -> Void) {
        timers[id] = (date, fire)
    }

    func cancel(_ id: CaptureTimerID) {
        timers[id] = nil
    }

    func fire(_ id: CaptureTimerID) {
        guard let timer = timers.removeValue(forKey: id) else { return }
        timer.fire()
    }
}

@MainActor
private final class Clock {
    var current = date()
    func set(_ offset: TimeInterval) { current = date(offset) }
}

@MainActor
private final class Harness {
    let root: URL
    let defaultsName = "LeanMemoTests-\(UUID().uuidString)"
    let defaults: UserDefaults
    let settings: AppSettings
    let recorder = FakeRecorder()
    let scheduler = ManualScheduler()
    let clock = Clock()
    let store: SessionStore
    var freeBytes: Int64? = 10_000_000_000
    private(set) var coordinator: CaptureCoordinator!

    let zoom = AudioClient(pid: 1, bundleID: "us.zoom.xos")

    init(storeAvailable: Bool = true, recordingAllowed: Bool = true) throws {
        root = try makeTemporaryDirectory()
        defaults = try #require(UserDefaults(suiteName: defaultsName))
        settings = AppSettings(defaults: defaults)
        store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        let clock = clock
        coordinator = CaptureCoordinator(
            store: storeAvailable ? store : nil, settings: settings, recorder: recorder, scheduler: scheduler,
            now: { clock.current }, calendar: utcCalendar, ownBundleID: AppIdentity.bundleIdentifier,
            noteTitle: "Note", freeSpace: { [unowned self] _ in self.freeBytes },
            recordingAllowed: recordingAllowed
        )
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: defaultsName)
    }

    /// Brings a Zoom call through detection to the running countdown.
    func detectCall() {
        coordinator.micClientsChanged([zoom])
        clock.set(2)
        scheduler.fire(.detectorRecheck)
    }

    func settle() async {
        await coordinator.idle()
        let isRecording: Bool
        switch coordinator.phase {
        case .recording, .paused: isRecording = true
        default: isRecording = false
        }
        #expect(recorder.isRunning == isRecording)
    }

    func sessions() -> [Session] {
        do {
            return try store.allSessions()
        } catch {
            Issue.record(error)
            return []
        }
    }
}

@MainActor
private func withHarness(recordingAllowed: Bool = true, _ body: (Harness) async throws -> Void) async throws {
    let harness = try Harness(recordingAllowed: recordingAllowed)
    defer { harness.cleanUp() }
    try await body(harness)
}

@MainActor
@Suite struct CaptureCoordinatorTests {
    @Test func autoRecordedCallEndsWithADoneSession() async throws {
        try await withHarness { h in
            h.detectCall()
            guard case .countdown(let meeting, let deadline) = h.coordinator.phase else {
                Issue.record("expected countdown")
                return
            }
            #expect(meeting.appName == "Zoom")
            #expect(deadline == date(7))
            #expect(h.coordinator.banner == .countdown(meeting, deadline: deadline))
            #expect(h.coordinator.indicator == .detected)

            h.clock.set(7)
            h.scheduler.fire(.countdown)
            await h.settle()
            #expect(h.coordinator.indicator == .recording)
            #expect(h.coordinator.banner == .recordingStarted(meeting))
            let recording = try #require(h.sessions().first)
            #expect(recording.title == "Zoom")
            #expect(recording.kind == .meeting)
            #expect(recording.status == .recording)
            #expect(recording.audioFile == "audio.m4a")
            #expect(h.coordinator.activeSession == recording)
            #expect(FileManager.default.fileExists(atPath: h.root.appending(path: recording.folderPath).appending(path: "audio.m4a").path))

            h.coordinator.bannerDismissed()
            #expect(h.coordinator.banner == nil)

            h.clock.set(100)
            h.coordinator.micClientsChanged([])
            #expect(h.scheduler.timers[.grace]?.date == date(130))
            h.clock.set(130)
            h.scheduler.fire(.grace)
            await h.settle()
            let finished = try #require(h.sessions().first)
            #expect(finished.status == .done)
            #expect(finished.endedAt == date(130))
            #expect(h.coordinator.activeSession == nil)
            #expect(h.coordinator.phase == .idle)
            #expect(h.recorder.calls == ["start", "stop"])
        }
    }

    @Test func skipRecordsNothingAndDoesNotAskAgain() async throws {
        try await withHarness { h in
            h.detectCall()
            h.coordinator.send(.skip)
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.banner == nil)
            h.coordinator.micClientsChanged([h.zoom])
            #expect(h.coordinator.phase == .idle)
            await h.settle()
            #expect(h.recorder.calls.isEmpty)
            #expect(h.sessions().isEmpty)
            #expect(h.coordinator.liveMeeting?.appName == "Zoom")
        }
    }

    @Test func neverRecordDisablesTheAppInTheSettingsAndItIsNotDetectedAgain() async throws {
        try await withHarness { h in
            h.detectCall()
            h.coordinator.send(.neverRecordApp)
            #expect(h.settings.disabledMeetingAppIDs == ["zoom"])
            let excluded = try h.store.excludedAppIDs()
            #expect(excluded.isEmpty)
            #expect(h.coordinator.liveMeeting == nil)
            h.coordinator.micClientsChanged([])
            h.coordinator.micClientsChanged([h.zoom])
            #expect(h.scheduler.timers[.detectorRecheck] == nil)
            #expect(h.coordinator.phase == .idle)
            await h.settle()
            #expect(h.recorder.calls.isEmpty)
        }
    }

    @Test func settingsChangedAppliesTheEnabledSetting() async throws {
        try await withHarness { h in
            h.settings.isEnabled = false
            h.coordinator.settingsChanged()
            #expect(h.coordinator.phase == .disabled)
            h.settings.isEnabled = true
            h.coordinator.settingsChanged()
            #expect(h.coordinator.phase == .idle)
            await h.settle()
        }
    }

    @Test func settingsChangedAppliesAutoRecord() async throws {
        try await withHarness { h in
            h.settings.autoRecordMeetings = false
            h.coordinator.settingsChanged()
            h.detectCall()
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.liveMeeting?.appName == "Zoom")
            h.coordinator.send(.recordLiveMeeting)
            await h.settle()
            #expect(h.recorder.calls == ["start"])
            h.coordinator.send(.stop)
            await h.settle()
            h.settings.autoRecordMeetings = true
            h.coordinator.settingsChanged()
            h.coordinator.micClientsChanged([])
            h.coordinator.micClientsChanged([h.zoom])
            h.clock.set(10)
            h.scheduler.fire(.detectorRecheck)
            if case .countdown = h.coordinator.phase {} else { Issue.record("expected a countdown, got \(h.coordinator.phase)") }
        }
    }

    @Test func disablingAnAppEndsItsDetection() async throws {
        try await withHarness { h in
            h.detectCall()
            #expect(h.coordinator.liveMeeting?.appName == "Zoom")
            h.settings.disabledMeetingAppIDs = ["zoom"]
            h.coordinator.settingsChanged()
            #expect(h.coordinator.liveMeeting == nil)
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.banner == nil)
            h.settings.disabledMeetingAppIDs = []
            h.coordinator.settingsChanged()
            h.clock.set(10)
            h.scheduler.fire(.detectorRecheck)
            #expect(h.coordinator.liveMeeting?.appName == "Zoom")
            await h.settle()
        }
    }

    @Test func switchingTheLibraryRecoversFromUnavailableStorage() async throws {
        let h = try Harness(storeAvailable: false)
        defer { h.cleanUp() }
        h.coordinator.start()
        #expect(h.coordinator.attention.contains(.storageUnavailable))
        h.coordinator.setStore(h.store)
        #expect(!h.coordinator.attention.contains(.storageUnavailable))
        h.coordinator.send(.startNote)
        await h.settle()
        #expect(h.recorder.calls == ["start"])
        #expect(h.sessions().count == 1)
        h.coordinator.send(.stop)
        await h.settle()
    }

    @Test func microphoneDeniedLeavesNothingBehind() async throws {
        try await withHarness { h in
            h.recorder.microphoneGranted = false
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.attention == [.microphonePermission])
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.indicator == .attention)
            #expect(h.sessions().isEmpty)
            #expect(h.recorder.calls.isEmpty)
        }
    }

    @Test func recorderStartFailureRemovesTheSession() async throws {
        try await withHarness { h in
            h.recorder.failingStarts = 1
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.attention == [.recordingFailed])
            #expect(h.coordinator.phase == .idle)
            #expect(h.sessions().isEmpty)
            let month = h.root.appending(path: "Sessions/2026-12")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: month.path)
            #expect(leftovers.isEmpty)
            #expect(h.coordinator.activeSession == nil)
        }
    }

    @Test func aFailedStartDoesNotAffectALaterRecording() async throws {
        try await withHarness { h in
            h.recorder.failingStarts = 1
            h.coordinator.send(.startNote)
            h.coordinator.send(.stop)
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.phase.isRecordingPhase)
            #expect(h.coordinator.activeSession != nil)
            #expect(h.recorder.calls == ["start"])
        }
    }

    @Test func recorderFailingMidRecordingMarksTheSessionInterrupted() async throws {
        try await withHarness { h in
            h.coordinator.send(.startNote)
            await h.settle()
            h.clock.set(30)
            h.recorder.failByItself()
            h.coordinator.recorderFailed()
            await h.settle()
            let session = try #require(h.sessions().first)
            #expect(session.status == .interrupted)
            #expect(session.endedAt == date(30))
            #expect(h.coordinator.attention == [.recordingFailed])
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.activeSession == nil)
            #expect(h.coordinator.indicator == .attention)

            h.coordinator.dismiss(.recordingFailed)
            #expect(h.coordinator.indicator == .idle)
        }
    }

    @Test func pauseAndMuteWriteMarkersWithOffsets() async throws {
        try await withHarness { h in
            h.coordinator.send(.startNote)
            h.clock.set(10)
            h.coordinator.send(.pause)
            h.clock.set(20)
            h.coordinator.send(.resume)
            h.clock.set(30)
            h.coordinator.send(.toggleMicMute)
            h.clock.set(45)
            h.coordinator.send(.toggleMicMute)
            h.clock.set(60)
            h.coordinator.send(.stop)
            await h.settle()
            let session = try #require(h.sessions().first)
            let markers = try h.store.markers(for: try #require(session.id))
            #expect(markers.map(\.kind) == [.pause, .mute])
            #expect(markers.map(\.startMs) == [10_000, 30_000])
            #expect(markers.map(\.endMs) == [20_000, 45_000])
            #expect(session.title == "Note")
            #expect(session.kind == .note)
            #expect(h.recorder.calls == ["start", "pause", "resume", "mute", "unmute", "stop"])
        }
    }

    @Test func rapidStartStopStartKeepsTheCallOrder() async throws {
        try await withHarness { h in
            h.coordinator.send(.startNote)
            h.coordinator.send(.stop)
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.recorder.calls == ["start", "stop", "start"])
            let sessions = h.sessions()
            #expect(sessions.map(\.status) == [.recording, .done])
            #expect(h.coordinator.activeSession == sessions.first)
        }
    }

    @Test func lowDiskSpaceRefusesToRecord() async throws {
        try await withHarness { h in
            h.freeBytes = 100 * 1_024 * 1_024
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.attention == [.diskSpaceLow])
            #expect(h.coordinator.phase == .idle)
            #expect(h.recorder.calls.isEmpty)
            #expect(h.sessions().isEmpty)
        }
    }

    @Test func missingStorageRootRefusesToRecord() async throws {
        try await withHarness { h in
            try FileManager.default.removeItem(at: h.root)
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.attention == [.storageUnavailable])
            #expect(h.coordinator.phase == .idle)
            #expect(h.recorder.calls.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: h.root.path))
        }
    }

    @Test func unavailableStoreRefusesToRecord() async throws {
        let h = try Harness(storeAvailable: false)
        defer { h.cleanUp() }
        h.coordinator.start()
        #expect(h.coordinator.attention == [.storageUnavailable])
        h.coordinator.send(.startNote)
        await h.settle()
        #expect(h.coordinator.attention == [.storageUnavailable])
        #expect(h.coordinator.phase == .idle)
        #expect(h.recorder.calls.isEmpty)
    }

    @Test func aSuccessfulStartClearsStaleAttention() async throws {
        try await withHarness { h in
            h.freeBytes = 0
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.attention == [.diskSpaceLow])
            h.freeBytes = 10_000_000_000
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.attention.isEmpty)
            #expect(h.coordinator.phase.isRecordingPhase)
        }
    }

    @Test func launchMarksUnfinishedSessionsInterrupted() async throws {
        try await withHarness { h in
            let session = try h.store.createSession(kind: .note, appID: nil, appName: nil, title: "Note", startedAt: date(-600), calendar: utcCalendar)
            let id = try #require(session.id)
            try h.store.openMarker(sessionID: id, kind: .pause, startMs: 5_000)
            h.clock.set(0)
            h.coordinator.start()
            let stored = try #require(try h.store.session(id: id))
            #expect(stored.status == .interrupted)
            #expect(stored.endedAt == date(0))
            let markers = try h.store.markers(for: id)
            #expect(markers.first?.endMs == 600_000)
            await h.settle()
        }
    }

    @Test func retentionRemovesExpiredAudio() async throws {
        try await withHarness { h in
            h.settings.audioRetention = .days7
            let old = try h.store.createSession(kind: .note, appID: nil, appName: nil, title: "Old", startedAt: date(-30 * 86_400), calendar: utcCalendar)
            let recent = try h.store.createSession(kind: .note, appID: nil, appName: nil, title: "Recent", startedAt: date(-86_400), calendar: utcCalendar)
            var files: [URL] = []
            for session in [old, recent] {
                let id = try #require(session.id)
                let file = h.root.appending(path: session.folderPath).appending(path: "audio.m4a")
                try Data("audio".utf8).write(to: file)
                try h.store.setAudioFile("audio.m4a", for: id)
                try h.store.finishSession(id: id, endedAt: session.startedAt.addingTimeInterval(60))
                files.append(file)
            }
            h.coordinator.runRetention()
            let oldStored = try h.store.session(id: try #require(old.id))
            let recentStored = try h.store.session(id: try #require(recent.id))
            #expect(oldStored?.audioFile == nil)
            #expect(recentStored?.audioFile == "audio.m4a")
            #expect(!FileManager.default.fileExists(atPath: files[0].path))
            #expect(FileManager.default.fileExists(atPath: files[1].path))
        }
    }

    @Test func silentSystemAudioAttentionIsSetAndCleared() async throws {
        try await withHarness { h in
            h.coordinator.systemAudioSilent(true)
            #expect(h.coordinator.attention.isEmpty)

            h.coordinator.send(.startNote)
            await h.settle()
            h.coordinator.systemAudioSilent(true)
            #expect(h.coordinator.attention == [.systemAudioSilent])
            h.coordinator.systemAudioSilent(false)
            #expect(h.coordinator.attention.isEmpty)

            h.coordinator.systemAudioSilent(true)
            h.coordinator.send(.stop)
            await h.settle()
            #expect(h.coordinator.attention.isEmpty)
        }
    }

    @Test func disablingWhileRecordingStopsAndFinishesTheSession() async throws {
        try await withHarness { h in
            h.coordinator.send(.startNote)
            await h.settle()
            h.clock.set(20)
            h.coordinator.send(.setEnabled(false))
            await h.settle()
            #expect(h.coordinator.phase == .disabled)
            #expect(h.coordinator.indicator == .disabled)
            #expect(!h.settings.isEnabled)
            let session = try #require(h.sessions().first)
            #expect(session.status == .done)
            #expect(session.endedAt == date(20))
            #expect(h.recorder.calls == ["start", "stop"])
        }
    }

    @Test func aStopErrorStillFinishesTheSession() async throws {
        try await withHarness { h in
            h.coordinator.send(.startNote)
            await h.settle()
            h.recorder.stopError = FakeRecorderError()
            h.coordinator.send(.stop)
            await h.settle()
            #expect(h.sessions().first?.status == .done)
        }
    }

    @Test func startingANoteFromTheCountdownRecordsTheMeeting() async throws {
        try await withHarness { h in
            h.detectCall()
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.scheduler.timers[.countdown] == nil)
            #expect(h.sessions().first?.title == "Zoom")
            guard case .recordingStarted(let meeting) = h.coordinator.banner else {
                Issue.record("expected the recording-started banner")
                return
            }
            #expect(meeting.appName == "Zoom")
        }
    }
}

/// The licence gate: when recording is not allowed nothing starts, and a change never interrupts a running recording.
@MainActor
@Suite struct CaptureCoordinatorLicenceTests {
    @Test func aDetectedCallShowsNoBannerAndRecordsNothing() async throws {
        try await withHarness(recordingAllowed: false) { h in
            h.detectCall()
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.banner == nil)
            #expect(h.coordinator.liveMeeting?.appName == "Zoom")
            #expect(h.scheduler.timers[.countdown] == nil)
            await h.settle()
            #expect(h.recorder.calls.isEmpty)
            #expect(h.sessions().isEmpty)
        }
    }

    @Test func startNoteAndTheLiveCallButtonDoNothing() async throws {
        try await withHarness(recordingAllowed: false) { h in
            h.coordinator.send(.startNote)
            h.detectCall()
            h.coordinator.send(.recordLiveMeeting)
            await h.settle()
            #expect(h.coordinator.phase == .idle)
            #expect(h.recorder.calls.isEmpty)
            #expect(h.sessions().isEmpty)
        }
    }

    @Test func theIndicatorShowsTheDisabledArtworkWhileIdle() async throws {
        try await withHarness(recordingAllowed: false) { h in
            #expect(h.coordinator.indicator == .disabled)
            h.coordinator.setRecordingAllowed(true)
            #expect(h.coordinator.indicator == .idle)
        }
    }

    @Test func becomingLicensedTakesEffectAtOnce() async throws {
        try await withHarness(recordingAllowed: false) { h in
            h.coordinator.setRecordingAllowed(true)
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.coordinator.indicator == .recording)
            #expect(h.recorder.calls == ["start"])
        }
    }

    @Test func becomingLicensedOffersACallThatIsAlreadyLive() async throws {
        try await withHarness(recordingAllowed: false) { h in
            h.detectCall()
            #expect(h.coordinator.banner == nil)
            h.coordinator.setRecordingAllowed(true)
            guard case .countdown = h.coordinator.phase else {
                Issue.record("expected a countdown, got \(h.coordinator.phase)")
                return
            }
            #expect(h.coordinator.banner != nil)
        }
    }

    @Test func theLicenceBeingRemovedWhileIdleStopsDetectionAndStartNote() async throws {
        try await withHarness { h in
            h.coordinator.setRecordingAllowed(false)
            #expect(h.coordinator.indicator == .disabled)
            h.detectCall()
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.banner == nil)
            h.coordinator.send(.startNote)
            await h.settle()
            #expect(h.recorder.calls.isEmpty)
        }
    }

    @Test func theLicenceBeingRemovedCancelsACountdown() async throws {
        try await withHarness { h in
            h.detectCall()
            h.coordinator.setRecordingAllowed(false)
            #expect(h.coordinator.phase == .idle)
            #expect(h.coordinator.banner == nil)
            #expect(h.scheduler.timers[.countdown] == nil)
            await h.settle()
            #expect(h.recorder.calls.isEmpty)
        }
    }

    @Test func aRunningRecordingIsNeverInterrupted() async throws {
        try await withHarness { h in
            h.coordinator.send(.startNote)
            await h.settle()
            h.coordinator.setRecordingAllowed(false)
            #expect(h.coordinator.indicator == .recording)
            h.coordinator.send(.pause)
            await h.settle()
            #expect(h.coordinator.indicator == .paused)
            h.coordinator.send(.resume)
            h.coordinator.send(.stop)
            await h.settle()
            #expect(h.recorder.calls == ["start", "pause", "resume", "stop"])
            #expect(h.sessions().first?.status == .done)
            #expect(h.coordinator.indicator == .disabled)
        }
    }

    @Test func recordedSessionsStayInTheStore() async throws {
        try await withHarness { h in
            h.coordinator.send(.startNote)
            await h.settle()
            h.coordinator.send(.stop)
            await h.settle()
            h.coordinator.setRecordingAllowed(false)
            #expect(h.sessions().count == 1)
        }
    }
}

private extension CapturePhase {
    var isRecordingPhase: Bool {
        switch self {
        case .recording, .paused: true
        default: false
        }
    }
}
