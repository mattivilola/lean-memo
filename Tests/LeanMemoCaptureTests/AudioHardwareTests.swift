// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoCapture

@MainActor
@Suite(.serialized, .enabled(if: audioHardwareTestsEnabled, "set LEANMEMO_AUDIO_TESTS=1 to run tests that use real audio hardware"))
struct AudioHardwareTests {
    private func record(
        seconds: Double, tone: Double? = nil, actions: [(at: Double, run: (AudioRecorder) -> Void)] = []
    ) async throws -> (url: URL, summary: RecordingSummary) {
        let events = EventLog()
        let recorder = AudioRecorder { events.append($0) }
        let url = temporaryRecordingURL()
        let sound = try QuietSound(seconds: tone ?? seconds + 2)
        defer { sound.stop() }
        try await recorder.start(writingTo: url)
        #expect(recorder.isRecording)
        var elapsed = 0.0
        for action in actions.sorted(by: { $0.at < $1.at }) {
            try await Task.sleep(for: .seconds(action.at - elapsed))
            elapsed = action.at
            action.run(recorder)
        }
        try await Task.sleep(for: .seconds(seconds - elapsed))
        let summary = try await recorder.stop()
        #expect(!recorder.isRecording)
        #expect(events.failures.isEmpty)
        return (url, summary)
    }

    @Test func recordsPlayableStereoFileWithSystemAudioOnTheRight() async throws {
        let (url, summary) = try await record(seconds: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.isPlayable))
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let description = try #require(try await track.load(.formatDescriptions).first)
        let basic = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee)
        #expect(basic.mChannelsPerFrame == 2)
        #expect(basic.mSampleRate == 24_000)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 4) < 0.3)
        #expect(abs(summary.duration - 4) < 0.3)
        #expect(summary.droppedFrames == 0)
        let decoded = try decode(url)
        #expect(decoded.peak(of: decoded.right, from: 1, to: 3) > 0.01)
    }

    @Test func pausedTimeIsNotWritten() async throws {
        let (url, summary) = try await record(
            seconds: 4,
            actions: [(1.5, { $0.pause() }), (2.5, { $0.resume() })])
        defer { try? FileManager.default.removeItem(at: url) }
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        #expect(abs(duration - 3) < 0.4)
        #expect(abs(summary.duration - 3) < 0.4)
    }

    @Test func mutedMicrophoneIsDigitalSilenceAndSystemAudioContinues() async throws {
        let (url, _) = try await record(
            seconds: 5,
            actions: [(1.5, { $0.setMicMuted(true) }), (3.5, { $0.setMicMuted(false) })])
        defer { try? FileManager.default.removeItem(at: url) }
        let decoded = try decode(url)
        #expect(decoded.peak(of: decoded.left, from: 1.9, to: 3.1) < 0.001)
        #expect(decoded.peak(of: decoded.right, from: 1.9, to: 3.1) > 0.01)
        #expect(decoded.peak(of: decoded.left, from: 4, to: 5) > 0)
    }

    @Test func canRecordAgainAfterStopping() async throws {
        let recorder = AudioRecorder { _ in }
        for _ in 0..<2 {
            let url = temporaryRecordingURL()
            defer { try? FileManager.default.removeItem(at: url) }
            try await recorder.start(writingTo: url)
            await #expect(throws: RecorderError.alreadyRecording) {
                try await recorder.start(writingTo: temporaryRecordingURL())
            }
            try await Task.sleep(for: .seconds(1.5))
            let summary = try await recorder.stop()
            #expect(abs(summary.duration - 1.5) < 0.3)
            #expect(try await AVURLAsset(url: url).load(.isPlayable))
        }
        await #expect(throws: RecorderError.notRecording) { try await recorder.stop() }
    }

    @Test func monitorReportsAHelperProcessOpeningAndReleasingTheMicrophone() async throws {
        let seen = EventLog()
        let monitor = AudioProcessMonitor { seen.append(clients: $0) }
        monitor.start()
        defer { monitor.stop() }
        let holder = try MicrophoneHolder(seconds: 4)
        let pid = holder.process.processIdentifier
        try await waitUntil(timeout: 8) { monitor.micClients.contains { $0.pid == pid } }
        #expect(seen.clientSets.contains { $0.contains { $0.pid == pid } })
        holder.process.waitUntilExit()
        try await waitUntil(timeout: 5) { !monitor.micClients.contains { $0.pid == pid } }
        #expect(!monitor.micClients.contains { $0.pid == getpid() })
    }

    private func waitUntil(timeout: Double, _ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw TestFailure(description: "condition not met in \(timeout) s") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

@MainActor
final class EventLog {
    private(set) var events: [AudioRecorder.Event] = []
    private(set) var clientSets: [Set<AudioClient>] = []

    var failures: [AudioRecorder.Event] {
        events.filter { if case .failed = $0 { true } else { false } }
    }

    func append(_ event: AudioRecorder.Event) { events.append(event) }
    func append(clients: Set<AudioClient>) { clientSets.append(clients) }
}
