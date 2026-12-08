// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
private final class FakeSystem: WelcomeSystem {
    var microphone = PermissionStatus.notAsked
    var microphoneAfterRequest = PermissionStatus.allowed
    var screenRecording = false
    var testSucceeds = true
    private(set) var requests = 0
    private(set) var tests = 0

    func microphoneStatus() -> PermissionStatus { microphone }

    func requestMicrophone() async {
        requests += 1
        microphone = microphoneAfterRequest
    }

    func isScreenRecordingPermitted() -> Bool { screenRecording }

    func testSystemAudio() async -> Bool {
        tests += 1
        return testSucceeds
    }
}

private struct FakeFileVault: FileVaultReading {
    var answer: Bool?
    func isOn() async -> Bool? { answer }
}

@MainActor
@Suite struct WelcomeSystemModelTests {
    private func model(
        _ system: FakeSystem, fileVault: Bool? = nil, isCaptureIdle: Bool = true
    ) -> WelcomeSystemModel {
        WelcomeSystemModel(system: system, fileVault: FakeFileVault(answer: fileVault), isCaptureIdle: { isCaptureIdle })
    }

    @Test func startsWithWhatTheSystemSays() {
        let system = FakeSystem()
        system.microphone = .denied
        system.screenRecording = true
        #expect(model(system).permissions == WelcomePermissionsState(microphone: .denied, systemAudio: .notAsked, screenRecording: .allowed))
        system.screenRecording = false
        #expect(model(system).permissions.screenRecording == .denied)
    }

    @Test func allowingTheMicrophoneAsksOnceAndShowsTheAnswer() async {
        let system = FakeSystem()
        let model = model(system)
        await model.allowMicrophone()
        #expect(system.requests == 1)
        #expect(model.permissions.microphone == .allowed)
        system.microphoneAfterRequest = .denied
        system.microphone = .notAsked
        await model.allowMicrophone()
        #expect(model.permissions.microphone == .denied)
    }

    @Test func theSystemAudioTestRunsAndTheRowSaysItAsked() async {
        let system = FakeSystem()
        system.microphone = .allowed
        let model = model(system)
        await model.allowSystemAudio()
        #expect(system.tests == 1)
        #expect(model.permissions.systemAudio == .asked)
    }

    @Test func aTestThatCannotRunLeavesMacOSToAskLater() async {
        let system = FakeSystem()
        system.microphone = .allowed
        system.testSucceeds = false
        let model = model(system)
        await model.allowSystemAudio()
        #expect(model.permissions.systemAudio == .unavailable)
    }

    @Test func theTestDoesNotRunWithoutTheMicrophoneOrDuringARecording() async {
        let denied = FakeSystem()
        denied.microphone = .denied
        let withoutMicrophone = model(denied)
        await withoutMicrophone.allowSystemAudio()
        #expect(denied.tests == 0)
        #expect(withoutMicrophone.permissions.systemAudio == .notAsked)

        let busy = FakeSystem()
        busy.microphone = .allowed
        let duringRecording = model(busy, isCaptureIdle: false)
        await duringRecording.allowSystemAudio()
        #expect(busy.tests == 0)
        #expect(duringRecording.permissions.systemAudio == .notAsked)
    }

    @Test func refreshReadsThePermissionsAgain() async {
        let system = FakeSystem()
        let model = model(system)
        system.microphone = .allowed
        system.screenRecording = true
        await model.refresh()
        #expect(model.permissions.microphone == .allowed)
        #expect(model.permissions.screenRecording == .allowed)
    }

    @Test(arguments: [(true as Bool?, FileVaultState.on), (false, .off), (nil, .unknown)])
    func fileVaultShowsWhatMacOSSaysAndNothingElse(answer: Bool?, expected: FileVaultState) async {
        let model = model(FakeSystem(), fileVault: answer)
        #expect(model.fileVault == .unknown)
        await model.refresh()
        #expect(model.fileVault == expected)
    }
}
