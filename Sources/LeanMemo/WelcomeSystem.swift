// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
import LeanMemoCapture
import LeanMemoCore
import LeanMemoUI
import Observation

/// What the guide asks of macOS and reads back. The real one talks to the system; tests use a fake.
@MainActor
protocol WelcomeSystem {
    func microphoneStatus() -> PermissionStatus
    func requestMicrophone() async
    func isScreenRecordingPermitted() -> Bool
    /// Records one second of the microphone and the system audio into a temporary file and discards it, which makes macOS
    /// ask for System Audio Recording now. False when the capture could not start.
    func testSystemAudio() async -> Bool
}

@MainActor
struct SystemWelcomeSystem: WelcomeSystem {
    let screenshots: ScreenshotService

    func microphoneStatus() -> PermissionStatus { .microphone }

    func requestMicrophone() async {
        _ = await AudioRecorder.requestMicrophoneAccess()
    }

    func isScreenRecordingPermitted() -> Bool { screenshots.isPermitted }

    func testSystemAudio() async -> Bool {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LeanMemo-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return false
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = RecorderAdapter { _ in }
        do {
            try await recorder.start(writingTo: folder.appending(path: "test.m4a"))
        } catch {
            AppLog.app.error("the system audio test could not start: \(String(describing: error), privacy: .public)")
            return false
        }
        try? await Task.sleep(for: .seconds(1))
        _ = try? await recorder.stop()
        return true
    }
}

/// The permissions and the FileVault state the guide shows, and the requests it makes.
@MainActor @Observable
final class WelcomeSystemModel {
    private(set) var microphone: PermissionStatus
    private(set) var systemAudio = WelcomePermissionsState.SystemAudio.notAsked
    private(set) var screenRecording: PermissionStatus
    private(set) var fileVault = FileVaultState.unknown

    @ObservationIgnored private let system: any WelcomeSystem
    @ObservationIgnored private let fileVaultReader: any FileVaultReading
    @ObservationIgnored private let isCaptureIdle: () -> Bool

    init(system: any WelcomeSystem, fileVault: any FileVaultReading, isCaptureIdle: @escaping () -> Bool) {
        self.system = system
        fileVaultReader = fileVault
        self.isCaptureIdle = isCaptureIdle
        microphone = system.microphoneStatus()
        screenRecording = Self.screenRecording(system)
    }

    var permissions: WelcomePermissionsState {
        WelcomePermissionsState(microphone: microphone, systemAudio: systemAudio, screenRecording: screenRecording)
    }

    /// The person may have changed a permission or FileVault in System Settings.
    func refresh() async {
        microphone = system.microphoneStatus()
        screenRecording = Self.screenRecording(system)
        let isOn = await fileVaultReader.isOn()
        fileVault = isOn.map { $0 ? .on : .off } ?? .unknown
    }

    func allowMicrophone() async {
        await system.requestMicrophone()
        microphone = system.microphoneStatus()
    }

    /// Runs the test capture once at a time, and never while a call is being recorded.
    func allowSystemAudio() async {
        guard systemAudio != .asking, microphone != .denied, isCaptureIdle() else { return }
        systemAudio = .asking
        systemAudio = await system.testSystemAudio() ? .asked : .unavailable
        microphone = system.microphoneStatus()
    }

    private static func screenRecording(_ system: any WelcomeSystem) -> PermissionStatus {
        system.isScreenRecordingPermitted() ? .allowed : .denied
    }
}
