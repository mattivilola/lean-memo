// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
@Suite(.serialized) struct AudioPlayerTests {
    private static let sampleRate = 48_000.0
    private static let renderFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)

    /// A stereo file of `seconds`: a 440 Hz tone of amplitude 0.5 on the left and 880 Hz of 0.25 on the right.
    private func makeFile(seconds: Double, channels: AVAudioChannelCount = 2, in directory: URL) throws -> URL {
        let url = directory.appending(path: "audio-\(channels).caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: channels))
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(seconds * Self.sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try #require(buffer.floatChannelData)
        for index in 0..<Int(frames) {
            data[0][index] = 0.5 * sin(Float(index) * 2 * .pi * 440 / Float(Self.sampleRate))
            if channels > 1 { data[1][index] = 0.25 * sin(Float(index) * 2 * .pi * 880 / Float(Self.sampleRate)) }
        }
        try file.write(from: buffer)
        return url
    }

    private func makePlayer(seconds: Double = 6, channels: AVAudioChannelCount = 2, _ body: (AudioPlayer, PlaybackState) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "LeanMemoAppTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = PlaybackState()
        let player = AudioPlayer(state: state)
        try player.engine.enableManualRenderingMode(.offline, format: try #require(Self.renderFormat), maximumFrameCount: 4_096)
        try await player.load(url: makeFile(seconds: seconds, channels: channels, in: directory), sessionID: 7)
        try await body(player, state)
        player.unload()
    }

    /// Renders `seconds` of output and returns the RMS level of each channel.
    private func render(_ player: AudioPlayer, seconds: Double = 0.5) throws -> (left: Float, right: Float) {
        let format = try #require(Self.renderFormat)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        var sums: [Float] = [0, 0]
        var total = 0
        var remaining = Int(seconds * Self.sampleRate)
        while remaining > 0 {
            let frames = AVAudioFrameCount(min(remaining, 4_096))
            _ = try player.engine.renderOffline(frames, to: buffer)
            let data = try #require(buffer.floatChannelData)
            for channel in 0..<2 { for index in 0..<Int(buffer.frameLength) { sums[channel] += data[channel][index] * data[channel][index] } }
            total += Int(buffer.frameLength)
            remaining -= Int(frames)
        }
        return ((sums[0] / Float(total)).squareRoot(), (sums[1] / Float(total)).squareRoot())
    }

    @Test func loadPublishesTheSessionAndDuration() async throws {
        try await makePlayer { _, state in
            #expect(state.sessionID == 7)
            #expect(abs(state.duration - 6) < 0.001)
            #expect(state.position == 0)
            #expect(!state.isPlaying)
        }
    }

    @Test func bothPlaysEachSideInItsOwnEar() async throws {
        try await makePlayer { player, _ in
            player.play()
            let level = try render(player)
            #expect(abs(level.left - 0.354) < 0.02)
            #expect(abs(level.right - 0.177) < 0.02)
        }
    }

    @Test func meOnlyPlaysTheLeftChannelInBothEars() async throws {
        try await makePlayer { player, _ in
            player.setBalance(.me)
            player.play()
            let level = try render(player)
            #expect(abs(level.left - 0.354) < 0.02)
            #expect(abs(level.right - 0.354) < 0.02)
        }
    }

    @Test func othersOnlyPlaysTheRightChannelInBothEars() async throws {
        try await makePlayer { player, state in
            player.setBalance(.others)
            #expect(state.balance == .others)
            player.play()
            let level = try render(player)
            #expect(abs(level.left - 0.177) < 0.02)
            #expect(abs(level.right - 0.177) < 0.02)
        }
    }

    @Test func balanceChangesWhilePlaying() async throws {
        try await makePlayer { player, _ in
            player.play()
            _ = try render(player, seconds: 0.2)
            player.setBalance(.others)
            let level = try render(player, seconds: 0.5)
            #expect(abs(level.left - 0.177) < 0.03)
            #expect(abs(level.right - 0.177) < 0.03)
        }
    }

    @Test func aMonoFileIsTheMicrophoneOnly() async throws {
        try await makePlayer(channels: 1) { player, _ in
            player.play()
            let both = try render(player)
            #expect(abs(both.left - 0.354) < 0.02)
            #expect(abs(both.right - 0.354) < 0.02)
            player.setBalance(.others)
            _ = try render(player, seconds: 0.2)
            let others = try render(player)
            #expect(others.left < 0.001)
            #expect(others.right < 0.001)
        }
    }

    @Test func positionFollowsPlaybackAndPauseHoldsIt() async throws {
        try await makePlayer { player, state in
            player.play()
            _ = try render(player, seconds: 1)
            #expect(abs(player.position - 1) < 0.1)
            player.pause()
            let held = player.position
            #expect(abs(held - 1) < 0.1)
            #expect(!state.isPlaying)
            #expect(state.position == held)
            player.play()
            _ = try render(player, seconds: 1)
            #expect(abs(player.position - (held + 1)) < 0.1)
        }
    }

    @Test func seekIsImmediateWhilePlayingAndWhilePaused() async throws {
        try await makePlayer { player, state in
            player.play()
            _ = try render(player, seconds: 0.5)
            player.seek(to: 4)
            _ = try render(player, seconds: 0.5)
            #expect(abs(player.position - 4.5) < 0.1)
            player.pause()
            player.seek(to: 2)
            #expect(player.position == 2)
            #expect(state.position == 2)
            #expect(!state.isPlaying)
            player.skip(by: -15)
            #expect(player.position == 0)
            player.skip(by: 100)
            #expect(player.position == 6)
        }
    }

    @Test func doubleSpeedAdvancesTwiceAsFast() async throws {
        try await makePlayer(seconds: 12) { player, _ in
            player.setSpeed(2)
            player.play()
            _ = try render(player, seconds: 2)
            #expect(abs(player.position - 4) < 0.4)
        }
    }

    @Test func reachingTheEndStopsAndPlayRestartsFromTheStart() async throws {
        try await makePlayer(seconds: 1) { player, state in
            player.play()
            for _ in 0..<20 where state.isPlaying {
                _ = try render(player, seconds: 0.25)
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!state.isPlaying)
            #expect(player.position == 1)
            player.play()
            #expect(player.position < 0.1)
        }
    }

    @Test func hiddenWindowDoesNotPublishUntilVisibleAgain() async throws {
        try await makePlayer { player, state in
            player.isVisible = false
            player.play()
            #expect(!state.isPlaying)
            player.isVisible = true
            #expect(state.isPlaying)
        }
    }

    @Test func unloadStopsAndForgetsTheSession() async throws {
        try await makePlayer { player, state in
            player.play()
            player.unload()
            #expect(state.sessionID == nil)
            #expect(!state.isPlaying)
            #expect(state.duration == 0)
        }
    }

    @Test func unreadableFileThrows() async throws {
        let player = AudioPlayer(state: PlaybackState())
        await #expect(throws: AudioPlayer.PlayerError.self) {
            try await player.load(url: URL(filePath: "/nonexistent/audio.m4a"), sessionID: 1)
        }
    }

    @Test func routingTable() {
        func routes(_ balance: PlaybackState.Balance, inputs: Int) -> [[Float]] {
            (0..<inputs).map { input in (0..<2).map { AudioPlayer.volume(from: input, to: $0, of: inputs, balance: balance) } }
        }
        #expect(routes(.both, inputs: 2) == [[1, 0], [0, 1]])
        #expect(routes(.me, inputs: 2) == [[1, 1], [0, 0]])
        #expect(routes(.others, inputs: 2) == [[0, 0], [1, 1]])
        #expect(routes(.both, inputs: 1) == [[1, 1]])
        #expect(routes(.me, inputs: 1) == [[1, 1]])
        #expect(routes(.others, inputs: 1) == [[0, 0]])
    }
}
