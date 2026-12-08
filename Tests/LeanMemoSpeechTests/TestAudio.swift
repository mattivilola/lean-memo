// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation

func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "LeanMemoSpeechTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func withTemporaryDirectory<Result>(_ body: (URL) async throws -> Result) async throws -> Result {
    let url = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: url) }
    return try await body(url)
}

/// A sine wave, with an optional stretch of digital silence in the middle.
func tone(frequency: Double, amplitude: Float, seconds: Double, sampleRate: Double, silence: Range<Double>? = nil) -> [Float] {
    (0..<Int(seconds * sampleRate)).map { index in
        let time = Double(index) / sampleRate
        if let silence, silence.contains(time) { return 0 }
        return amplitude * Float(sin(2 * .pi * frequency * time))
    }
}

/// Writes one array of samples per channel, as float WAV or, with `aac`, as AAC in an m4a.
func writeAudio(_ channels: [[Float]], to url: URL, sampleRate: Double, aac: Bool = false) throws {
    var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels.count]
    if aac {
        settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
    } else {
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        settings[AVLinearPCMBitDepthKey] = 32
        settings[AVLinearPCMIsFloatKey] = true
    }
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let frames = channels.map(\.count).max() ?? 0
    let chunk = 16_384
    var start = 0
    while start < frames {
        let count = min(chunk, frames - start)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
            let data = buffer.floatChannelData
        else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(count)
        for (index, samples) in channels.enumerated() {
            for frame in 0..<count {
                data[index][frame] = start + frame < samples.count ? samples[start + frame] : 0
            }
        }
        try file.write(from: buffer)
        start += count
    }
}

func peak(_ samples: [Float]) -> Float {
    samples.reduce(0) { max($0, abs($1)) }
}
