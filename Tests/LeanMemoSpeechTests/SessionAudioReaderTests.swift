// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
import Testing
@testable import LeanMemoSpeech

@Suite struct SessionAudioReaderTests {
    private func readAll(_ reader: SessionAudioReader, _ track: TranscriptTrack, framesPerPiece: Int = 8_192) throws -> (samples: [Float], largestPiece: Int) {
        let channel = try reader.channelReader(for: track, framesPerPiece: framesPerPiece)
        var samples: [Float] = []
        var largest = 0
        while let piece = try channel.nextPiece() {
            samples += piece
            largest = max(largest, piece.count)
        }
        return (samples, largest)
    }

    private func zeroCrossings(_ samples: [Float]) -> Int {
        zip(samples, samples.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
    }

    @Test(arguments: [16_000.0, 24_000.0, 48_000.0, 22_050.0])
    func stereoChannelsKeepTheirOwnTone(sampleRate: Double) async throws {
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "stereo.wav")
            let left = tone(frequency: 440, amplitude: 0.5, seconds: 3, sampleRate: sampleRate)
            let right = tone(frequency: 1_000, amplitude: 0.25, seconds: 3, sampleRate: sampleRate)
            try writeAudio([left, right], to: url, sampleRate: sampleRate)
            let reader = try SessionAudioReader(url: url)
            #expect(reader.tracks == [.microphone, .system])
            #expect(abs(reader.duration - 3) < 0.01)
            let microphone = try readAll(reader, .microphone)
            let system = try readAll(reader, .system)
            for (samples, frequency, amplitude) in [(microphone.samples, 440.0, Float(0.5)), (system.samples, 1_000.0, Float(0.25))] {
                #expect(abs(samples.count - 48_000) < 400)
                #expect(abs(peak(samples) - amplitude) < amplitude * 0.15)
                let expected = Int(2 * frequency * 3)
                #expect(abs(zeroCrossings(samples) - expected) < expected / 20)
            }
        }
    }

    @Test func piecesAreBounded() async throws {
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "long.wav")
            try writeAudio([tone(frequency: 300, amplitude: 0.5, seconds: 10, sampleRate: 48_000)], to: url, sampleRate: 48_000)
            let reader = try SessionAudioReader(url: url)
            let result = try readAll(reader, .microphone, framesPerPiece: 4_096)
            #expect(result.largestPiece <= 4_096 / 3 + 1_024)
            #expect(abs(result.samples.count - 160_000) < 400)
        }
    }

    @Test func monoFileHasOnlyTheMicrophone() async throws {
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "mono.wav")
            try writeAudio([tone(frequency: 440, amplitude: 0.5, seconds: 1, sampleRate: 24_000)], to: url, sampleRate: 24_000)
            let reader = try SessionAudioReader(url: url)
            #expect(reader.tracks == [.microphone])
            #expect(try readAll(reader, .microphone).samples.count > 15_000)
            #expect(throws: SessionAudioError.trackUnavailable(.system)) { try reader.channelReader(for: .system) }
        }
    }

    @Test func readsAACInM4A() async throws {
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "session.m4a")
            let left = tone(frequency: 440, amplitude: 0.5, seconds: 2, sampleRate: 24_000)
            try writeAudio([left, [Float](repeating: 0, count: left.count)], to: url, sampleRate: 24_000, aac: true)
            let reader = try SessionAudioReader(url: url)
            #expect(reader.tracks == [.microphone, .system])
            #expect(abs(reader.duration - 2) < 0.1)
            #expect(peak(try readAll(reader, .microphone).samples) > 0.3)
            #expect(peak(try readAll(reader, .system).samples) < 0.01)
        }
    }

    @Test func unreadableAndEmptyFilesFailWithTypedErrors() async throws {
        try await withTemporaryDirectory { directory in
            let missing = directory.appending(path: "missing.m4a")
            #expect(throws: SessionAudioError.unreadableFile(path: missing.path)) { try SessionAudioReader(url: missing) }
            let text = directory.appending(path: "text.m4a")
            try Data("not audio".utf8).write(to: text)
            #expect(throws: SessionAudioError.unreadableFile(path: text.path)) { try SessionAudioReader(url: text) }
            let empty = directory.appending(path: "empty.wav")
            try writeAudio([[]], to: empty, sampleRate: 24_000)
            #expect(throws: SessionAudioError.noAudio(path: empty.path)) { try SessionAudioReader(url: empty) }
        }
    }
}
