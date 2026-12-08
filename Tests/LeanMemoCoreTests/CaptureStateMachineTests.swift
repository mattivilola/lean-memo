// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct CaptureStateMachineTests {
    private let zoom = MeetingCandidate(appID: "zoom", appName: "Zoom", kind: .native)
    private let chrome = MeetingCandidate(appID: "chrome", appName: "Google Chrome", kind: .browser)

    private func capture(_ origin: SessionOrigin, at offset: TimeInterval = 5, muted: Bool = false, grace: TimeInterval? = nil) -> ActiveCapture {
        ActiveCapture(origin: origin, startedAt: date(offset), isMicMuted: muted, graceDeadline: grace.map { date($0) })
    }

    @discardableResult
    private func send(_ machine: inout CaptureStateMachine, _ event: CaptureEvent, auto: Bool = true, at offset: TimeInterval) -> [CaptureEffect] {
        machine.handle(event, autoRecord: auto, now: date(offset))
    }

    /// A machine recording `zoom` since t=5 (meeting started at t=0).
    private func recordingZoom() -> CaptureStateMachine {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        send(&machine, .timerFired(.countdown), at: 5)
        return machine
    }

    private func recordingNote() -> CaptureStateMachine {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .startNote, at: 0)
        return machine
    }

    // MARK: Initial state and enabling

    @Test func initialPhase() {
        #expect(CaptureStateMachine(isEnabled: true).phase == .idle)
        #expect(CaptureStateMachine(isEnabled: false).phase == .disabled)
    }

    @Test func disablingWhileIdleOrDisabled() {
        var machine = CaptureStateMachine(isEnabled: true)
        #expect(send(&machine, .setEnabled(false), at: 0).isEmpty)
        #expect(machine.phase == .disabled)
        #expect(send(&machine, .setEnabled(false), at: 1).isEmpty)
    }

    @Test func disablingDuringCountdown() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .setEnabled(false), at: 1) == [.hideBanner, .cancel(.countdown)])
        #expect(machine.phase == .disabled)
        #expect(machine.liveMeeting == zoom)
    }

    @Test func disablingWhileRecordingAndPaused() {
        var machine = recordingZoom()
        #expect(send(&machine, .setEnabled(false), at: 20) == [.stopRecording(endedAt: date(20))])
        #expect(machine.phase == .disabled)
        machine = recordingZoom()
        send(&machine, .pause, at: 10)
        #expect(send(&machine, .setEnabled(false), at: 20) == [.stopRecording(endedAt: date(20))])
    }

    @Test func disablingCancelsPendingGrace() {
        var machine = recordingZoom()
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .setEnabled(false), at: 25) == [.stopRecording(endedAt: date(25)), .cancel(.grace)])
        #expect(machine.liveMeeting == nil)
    }

    @Test func enablingWithoutLiveMeetingGoesIdle() {
        var machine = CaptureStateMachine(isEnabled: false)
        #expect(send(&machine, .setEnabled(true), at: 0).isEmpty)
        #expect(machine.phase == .idle)
    }

    @Test func enablingWhileMeetingLiveStartsCountdown() {
        var machine = CaptureStateMachine(isEnabled: false)
        #expect(send(&machine, .meetingStarted(zoom), at: 0).isEmpty)
        #expect(machine.phase == .disabled)
        #expect(machine.liveMeeting == zoom)
        #expect(send(&machine, .setEnabled(true), at: 10) == [.showBanner(zoom, deadline: date(15)), .schedule(.countdown, at: date(15))])
        #expect(machine.phase == .countdown(zoom, deadline: date(15)))
    }

    @Test func enablingWhileMeetingLiveWithoutAutoRecord() {
        var machine = CaptureStateMachine(isEnabled: false)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .setEnabled(true), auto: false, at: 10).isEmpty)
        #expect(machine.phase == .idle)
        #expect(machine.liveMeeting == zoom)
    }

    @Test func enablingWhileSuppressedMeetingLiveStaysIdle() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        send(&machine, .skip, at: 1)
        send(&machine, .setEnabled(false), at: 2)
        #expect(send(&machine, .setEnabled(true), at: 3).isEmpty)
        #expect(machine.phase == .idle)
    }

    @Test func enablingWhenAlreadyEnabledIsIgnored() {
        var machine = recordingZoom()
        let before = machine
        #expect(send(&machine, .setEnabled(true), at: 9).isEmpty)
        #expect(machine == before)
    }

    // MARK: meetingStarted

    @Test func meetingStartedFromIdleStartsCountdown() {
        var machine = CaptureStateMachine(isEnabled: true)
        #expect(send(&machine, .meetingStarted(zoom), at: 0) == [.showBanner(zoom, deadline: date(5)), .schedule(.countdown, at: date(5))])
        #expect(machine.phase == .countdown(zoom, deadline: date(5)))
        #expect(machine.liveMeeting == zoom)
    }

    @Test func meetingStartedWithoutAutoRecordOnlyTracks() {
        var machine = CaptureStateMachine(isEnabled: true)
        #expect(send(&machine, .meetingStarted(zoom), auto: false, at: 0).isEmpty)
        #expect(machine.phase == .idle)
        #expect(machine.liveMeeting == zoom)
    }

    @Test func meetingStartedWhileDisabledOnlyTracks() {
        var machine = CaptureStateMachine(isEnabled: false)
        #expect(send(&machine, .meetingStarted(zoom), at: 0).isEmpty)
        #expect(machine.phase == .disabled)
        #expect(machine.liveMeeting == zoom)
    }

    @Test func sameMeetingDuringCountdownIsIgnored() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .meetingStarted(zoom), at: 2).isEmpty)
        #expect(machine.phase == .countdown(zoom, deadline: date(5)))
    }

    @Test func otherMeetingDuringCountdownRestartsIt() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .meetingStarted(chrome), at: 2) == [
            .cancel(.countdown), .hideBanner, .showBanner(chrome, deadline: date(7)), .schedule(.countdown, at: date(7)),
        ])
        #expect(machine.phase == .countdown(chrome, deadline: date(7)))
        #expect(machine.liveMeeting == chrome)
    }

    @Test func sameMeetingDuringGraceCancelsGrace() {
        var machine = recordingZoom()
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .meetingStarted(zoom), at: 25) == [.cancel(.grace)])
        #expect(machine.phase == .recording(capture(.meeting(zoom))))
    }

    @Test func sameMeetingWithoutGraceIsIgnored() {
        var machine = recordingZoom()
        #expect(send(&machine, .meetingStarted(zoom), at: 20).isEmpty)
    }

    @Test func sameMeetingDuringGraceWhilePausedKeepsPaused() {
        var machine = recordingZoom()
        send(&machine, .pause, at: 10)
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .meetingStarted(zoom), at: 25) == [.cancel(.grace)])
        #expect(machine.phase == .paused(capture(.meeting(zoom))))
    }

    @Test func otherMeetingWhileRecordingStopsAndStartsCountdown() {
        var machine = recordingZoom()
        #expect(send(&machine, .meetingStarted(chrome), at: 20) == [
            .stopRecording(endedAt: date(20)), .showBanner(chrome, deadline: date(25)), .schedule(.countdown, at: date(25)),
        ])
        #expect(machine.phase == .countdown(chrome, deadline: date(25)))
    }

    @Test func otherMeetingWhileRecordingWithoutAutoRecordGoesIdle() {
        var machine = recordingZoom()
        #expect(send(&machine, .meetingStarted(chrome), auto: false, at: 20) == [.stopRecording(endedAt: date(20))])
        #expect(machine.phase == .idle)
    }

    @Test func otherMeetingDuringGraceCancelsGraceTimer() {
        var machine = recordingZoom()
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .meetingStarted(chrome), at: 25) == [
            .stopRecording(endedAt: date(25)), .cancel(.grace), .showBanner(chrome, deadline: date(30)), .schedule(.countdown, at: date(30)),
        ])
    }

    @Test func meetingStartedDuringNoteIsIgnoredButTracked() {
        var machine = recordingNote()
        #expect(send(&machine, .meetingStarted(zoom), at: 10).isEmpty)
        #expect(machine.phase == .recording(capture(.note, at: 0)))
        #expect(machine.liveMeeting == zoom)
    }

    // MARK: meetingEnded

    @Test func meetingEndedClearsLiveAndSuppressed() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        send(&machine, .skip, at: 1)
        #expect(machine.suppressedMeeting == zoom)
        #expect(send(&machine, .meetingEnded, at: 2).isEmpty)
        #expect(machine.liveMeeting == nil)
        #expect(machine.suppressedMeeting == nil)
    }

    @Test func meetingEndedDuringCountdownCancelsIt() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .meetingEnded, at: 2) == [.hideBanner, .cancel(.countdown)])
        #expect(machine.phase == .idle)
    }

    @Test func meetingEndedWhileRecordingStartsGrace() {
        var machine = recordingZoom()
        #expect(send(&machine, .meetingEnded, at: 20) == [.schedule(.grace, at: date(50))])
        #expect(machine.phase == .recording(capture(.meeting(zoom), grace: 50)))
    }

    @Test func meetingEndedTwiceKeepsOriginalGrace() {
        var machine = recordingZoom()
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .meetingEnded, at: 25).isEmpty)
        #expect(machine.phase == .recording(capture(.meeting(zoom), grace: 50)))
    }

    @Test func meetingEndedDoesNotAffectNotesOrIdle() {
        var machine = recordingNote()
        #expect(send(&machine, .meetingEnded, at: 5).isEmpty)
        #expect(machine.phase == .recording(capture(.note, at: 0)))
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .meetingEnded, at: 0).isEmpty)
        var disabled = CaptureStateMachine(isEnabled: false)
        #expect(send(&disabled, .meetingEnded, at: 0).isEmpty)
    }

    // MARK: timers

    @Test func countdownTimerStartsRecording() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .timerFired(.countdown), at: 5) == [.hideBanner, .startRecording(.meeting(zoom), startedAt: date(5))])
        #expect(machine.phase == .recording(capture(.meeting(zoom))))
    }

    @Test func staleTimersAreIgnored() {
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .timerFired(.countdown), at: 1).isEmpty)
        #expect(send(&idle, .timerFired(.grace), at: 1).isEmpty)
        var machine = recordingZoom()
        #expect(send(&machine, .timerFired(.countdown), at: 9).isEmpty)
        #expect(send(&machine, .timerFired(.grace), at: 9).isEmpty)
        #expect(machine.phase == .recording(capture(.meeting(zoom))))
        var countdown = CaptureStateMachine(isEnabled: true)
        send(&countdown, .meetingStarted(zoom), at: 0)
        #expect(send(&countdown, .timerFired(.grace), at: 3).isEmpty)
    }

    @Test func graceTimerStopsRecording() {
        var machine = recordingZoom()
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .timerFired(.grace), at: 50) == [.stopRecording(endedAt: date(50))])
        #expect(machine.phase == .idle)
    }

    // MARK: skip, never, notes

    @Test func skipDuringCountdown() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .skip, at: 1) == [.hideBanner, .cancel(.countdown)])
        #expect(machine.phase == .idle)
        #expect(machine.suppressedMeeting == zoom)
    }

    @Test func neverRecordAppDuringCountdown() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .neverRecordApp, at: 1) == [.hideBanner, .cancel(.countdown), .excludeApp(appID: "zoom")])
        #expect(machine.phase == .idle)
        #expect(machine.suppressedMeeting == zoom)
    }

    @Test func skipAndNeverAreIgnoredOutsideCountdown() {
        var machine = recordingZoom()
        #expect(send(&machine, .skip, at: 9).isEmpty)
        #expect(send(&machine, .neverRecordApp, at: 9).isEmpty)
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .skip, at: 0).isEmpty)
        #expect(send(&idle, .neverRecordApp, at: 0).isEmpty)
    }

    @Test func startNoteFromIdle() {
        var machine = CaptureStateMachine(isEnabled: true)
        #expect(send(&machine, .startNote, at: 3) == [.startRecording(.note, startedAt: date(3))])
        #expect(machine.phase == .recording(capture(.note, at: 3)))
    }

    @Test func startNoteDuringCountdownStartsMeetingNow() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        #expect(send(&machine, .startNote, at: 2) == [.hideBanner, .cancel(.countdown), .startRecording(.meeting(zoom), startedAt: date(2))])
        #expect(machine.phase == .recording(capture(.meeting(zoom), at: 2)))
    }

    @Test func recordLiveMeetingRecordsTheSkippedCallAsAMeeting() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        send(&machine, .skip, at: 1)
        #expect(send(&machine, .recordLiveMeeting, at: 10) == [.startRecording(.meeting(zoom), startedAt: date(10))])
        #expect(machine.phase == .recording(capture(.meeting(zoom), at: 10)))
        #expect(machine.suppressedMeeting == nil)
        #expect(send(&machine, .meetingEnded, at: 20) == [.schedule(.grace, at: date(20 + CaptureStateMachine.grace))])
    }

    @Test func recordLiveMeetingWorksWithAutoRecordOff() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), auto: false, at: 0)
        #expect(send(&machine, .recordLiveMeeting, auto: false, at: 3) == [.startRecording(.meeting(zoom), startedAt: date(3))])
    }

    @Test func recordLiveMeetingIgnoredWithoutALiveCallOrWhenBusy() {
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .recordLiveMeeting, at: 0).isEmpty)
        var note = recordingNote()
        send(&note, .meetingStarted(zoom), at: 1)
        #expect(send(&note, .recordLiveMeeting, at: 2).isEmpty)
        var disabled = CaptureStateMachine(isEnabled: false)
        send(&disabled, .meetingStarted(zoom), at: 0)
        #expect(send(&disabled, .recordLiveMeeting, at: 1).isEmpty)
    }

    @Test func startNoteIgnoredWhenRecordingPausedOrDisabled() {
        var machine = recordingZoom()
        #expect(send(&machine, .startNote, at: 9).isEmpty)
        send(&machine, .pause, at: 10)
        #expect(send(&machine, .startNote, at: 11).isEmpty)
        var disabled = CaptureStateMachine(isEnabled: false)
        #expect(send(&disabled, .startNote, at: 0).isEmpty)
        #expect(disabled.phase == .disabled)
    }

    // MARK: stop, pause, resume, mute, failure

    @Test func stopWhileRecordingSuppressesLiveMeeting() {
        var machine = recordingZoom()
        #expect(send(&machine, .stop, at: 30) == [.stopRecording(endedAt: date(30))])
        #expect(machine.phase == .idle)
        #expect(machine.suppressedMeeting == zoom)
    }

    @Test func stopCancelsPendingGrace() {
        var machine = recordingZoom()
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .stop, at: 25) == [.stopRecording(endedAt: date(25)), .cancel(.grace)])
        #expect(machine.suppressedMeeting == nil)
    }

    @Test func stopWhilePausedAndNoteStop() {
        var machine = recordingZoom()
        send(&machine, .pause, at: 10)
        #expect(send(&machine, .stop, at: 11) == [.stopRecording(endedAt: date(11))])
        var note = recordingNote()
        #expect(send(&note, .stop, at: 4) == [.stopRecording(endedAt: date(4))])
        #expect(note.suppressedMeeting == nil)
    }

    @Test func stopIgnoredWhenNotCapturing() {
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .stop, at: 0).isEmpty)
        send(&idle, .meetingStarted(zoom), at: 0)
        #expect(send(&idle, .stop, at: 1).isEmpty)
        #expect(idle.phase == .countdown(zoom, deadline: date(5)))
    }

    @Test func pauseAndResume() {
        var machine = recordingZoom()
        #expect(send(&machine, .pause, at: 10) == [.pauseRecording(at: date(10))])
        #expect(machine.phase == .paused(capture(.meeting(zoom))))
        #expect(send(&machine, .pause, at: 11).isEmpty)
        #expect(send(&machine, .resume, at: 12) == [.resumeRecording(at: date(12))])
        #expect(machine.phase == .recording(capture(.meeting(zoom))))
        #expect(send(&machine, .resume, at: 13).isEmpty)
    }

    @Test func pauseAndResumeIgnoredWhenNotApplicable() {
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .pause, at: 0).isEmpty)
        #expect(send(&idle, .resume, at: 0).isEmpty)
    }

    @Test func toggleMicMute() {
        var machine = recordingZoom()
        #expect(send(&machine, .toggleMicMute, at: 10) == [.setMicMuted(true, at: date(10))])
        #expect(machine.phase == .recording(capture(.meeting(zoom), muted: true)))
        #expect(send(&machine, .toggleMicMute, at: 11) == [.setMicMuted(false, at: date(11))])
        send(&machine, .pause, at: 12)
        #expect(send(&machine, .toggleMicMute, at: 13).isEmpty)
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .toggleMicMute, at: 0).isEmpty)
    }

    @Test func recorderFailureWhileRecording() {
        var machine = recordingZoom()
        #expect(send(&machine, .recorderFailed, at: 30) == [.recordingFailed])
        #expect(machine.phase == .idle)
        #expect(machine.suppressedMeeting == zoom)
    }

    @Test func recorderFailureWhilePausedWithGrace() {
        var machine = recordingZoom()
        send(&machine, .pause, at: 10)
        send(&machine, .meetingEnded, at: 20)
        #expect(send(&machine, .recorderFailed, at: 30) == [.recordingFailed, .cancel(.grace)])
        #expect(machine.phase == .idle)
    }

    @Test func recorderFailureIgnoredWhenNotCapturing() {
        var idle = CaptureStateMachine(isEnabled: true)
        #expect(send(&idle, .recorderFailed, at: 0).isEmpty)
    }

    // MARK: Scenarios

    @Test func autoRecordHappyPath() {
        var machine = CaptureStateMachine(isEnabled: true)
        #expect(send(&machine, .meetingStarted(zoom), at: 100).count == 2)
        #expect(send(&machine, .timerFired(.countdown), at: 105) == [.hideBanner, .startRecording(.meeting(zoom), startedAt: date(105))])
        #expect(send(&machine, .meetingEnded, at: 400) == [.schedule(.grace, at: date(430))])
        #expect(send(&machine, .timerFired(.grace), at: 430) == [.stopRecording(endedAt: date(430))])
        #expect(machine.phase == .idle)
        #expect(machine.liveMeeting == nil)
    }

    @Test func skipThenSameMeetingContinuesThenNewMeetingCountsDown() {
        var machine = CaptureStateMachine(isEnabled: true)
        send(&machine, .meetingStarted(zoom), at: 0)
        send(&machine, .skip, at: 1)
        #expect(send(&machine, .meetingStarted(zoom), at: 2).isEmpty)
        #expect(machine.phase == .idle)
        send(&machine, .meetingEnded, at: 60)
        #expect(send(&machine, .meetingStarted(zoom), at: 90) == [.showBanner(zoom, deadline: date(95)), .schedule(.countdown, at: date(95))])
    }

    @Test func micReleasedAndReacquiredWithinGraceIsOneSession() {
        var machine = recordingZoom()
        send(&machine, .meetingEnded, at: 100)
        #expect(send(&machine, .meetingStarted(zoom), at: 110) == [.cancel(.grace)])
        #expect(send(&machine, .timerFired(.grace), at: 130).isEmpty)
        #expect(machine.phase == .recording(capture(.meeting(zoom))))
        send(&machine, .meetingEnded, at: 200)
        #expect(send(&machine, .timerFired(.grace), at: 230) == [.stopRecording(endedAt: date(230))])
    }

    @Test func backToBackAppsStopFirstAndCountDownSecond() {
        var machine = recordingZoom()
        let effects = send(&machine, .meetingEnded, at: 100) + send(&machine, .meetingStarted(chrome), at: 101)
        #expect(effects == [
            .schedule(.grace, at: date(130)),
            .stopRecording(endedAt: date(101)), .cancel(.grace),
            .showBanner(chrome, deadline: date(106)), .schedule(.countdown, at: date(106)),
        ])
        #expect(send(&machine, .timerFired(.countdown), at: 106) == [.hideBanner, .startRecording(.meeting(chrome), startedAt: date(106))])
    }

    @Test func manualStopDuringLiveMeetingDoesNotRestart() {
        var machine = recordingZoom()
        send(&machine, .stop, at: 30)
        #expect(send(&machine, .meetingStarted(zoom), at: 31).isEmpty)
        #expect(machine.phase == .idle)
        send(&machine, .meetingEnded, at: 60)
        #expect(send(&machine, .meetingStarted(zoom), at: 70).count == 2)
    }

    @Test func noteInProgressWhenMeetingStartsContinues() {
        var machine = recordingNote()
        send(&machine, .meetingStarted(zoom), at: 10)
        send(&machine, .meetingEnded, at: 20)
        #expect(machine.phase == .recording(capture(.note, at: 0)))
        #expect(send(&machine, .timerFired(.grace), at: 50).isEmpty)
    }

    @Test func autoRecordOffNeverCountsDown() {
        var machine = CaptureStateMachine(isEnabled: true)
        #expect(send(&machine, .meetingStarted(zoom), auto: false, at: 0).isEmpty)
        #expect(machine.liveMeeting == zoom)
        #expect(send(&machine, .startNote, auto: false, at: 5) == [.startRecording(.note, startedAt: date(5))])
        #expect(send(&machine, .meetingEnded, auto: false, at: 10).isEmpty)
        #expect(machine.liveMeeting == nil)
    }

    @Test func pauseAcrossGraceDeadline() {
        var machine = recordingZoom()
        send(&machine, .pause, at: 10)
        send(&machine, .meetingEnded, at: 20)
        #expect(machine.phase == .paused(capture(.meeting(zoom), grace: 50)))
        #expect(send(&machine, .timerFired(.grace), at: 50) == [.stopRecording(endedAt: date(50))])
        #expect(machine.phase == .idle)
    }

    @Test func resumeKeepsGraceRunning() {
        var machine = recordingZoom()
        send(&machine, .pause, at: 10)
        send(&machine, .meetingEnded, at: 20)
        send(&machine, .resume, at: 30)
        #expect(machine.phase == .recording(capture(.meeting(zoom), grace: 50)))
    }

    @Test func enableWhileMeetingLiveThenRecord() {
        var machine = CaptureStateMachine(isEnabled: false)
        send(&machine, .meetingStarted(zoom), at: 0)
        send(&machine, .setEnabled(true), at: 10)
        send(&machine, .timerFired(.countdown), at: 15)
        #expect(machine.phase == .recording(capture(.meeting(zoom), at: 15)))
    }
}

@Suite struct IndicatorStateTests {
    private let zoom = MeetingCandidate(appID: "zoom", appName: "Zoom", kind: .native)

    private func indicator(_ phase: CapturePhase, attention: Bool = false, processing: Bool = false) -> IndicatorState {
        IndicatorState.indicator(for: phase, needsAttention: attention, isProcessing: processing)
    }

    @Test func priorities() {
        let capture = ActiveCapture(origin: .note, startedAt: date())
        var muted = capture
        muted.isMicMuted = true
        #expect(indicator(.disabled, attention: true, processing: true) == .disabled)
        #expect(indicator(.paused(muted), attention: true, processing: true) == .paused)
        #expect(indicator(.recording(muted), attention: true, processing: true) == .muted)
        #expect(indicator(.recording(capture), attention: true, processing: true) == .recording)
        #expect(indicator(.countdown(zoom, deadline: date()), attention: true, processing: true) == .detected)
        #expect(indicator(.idle, attention: true, processing: true) == .attention)
        #expect(indicator(.idle, processing: true) == .processing)
        #expect(indicator(.idle) == .idle)
    }
}
