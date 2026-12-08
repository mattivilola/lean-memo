// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation

/// Which part of a recording is transcribed. Lean Memo records stereo with the
/// user's microphone on the left and the other participants on the right.
public enum Channel: String, CaseIterable, Sendable {
    case left, right, mix
}

public enum AudioLoaderError: Error, CustomStringConvertible {
    case channelUnavailable(Channel, channelCount: Int)
    case conversionFailed(String)

    public var description: String {
        switch self {
        case .channelUnavailable(let channel, let count):
            return "the file has \(count) channel(s), so --channel \(channel.rawValue) is not available"
        case .conversionFailed(let reason):
            return "audio conversion failed: \(reason)"
        }
    }
}

/// Decodes any AVFoundation-readable file to 16 kHz mono Float32.
public enum AudioLoader {
    public static let targetSampleRate = 16_000.0

    public static func load(url: URL, channel: Channel) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let channelCount = Int(format.channelCount)
        if channel != .mix, channelCount < 2 {
            throw AudioLoaderError.channelUnavailable(channel, channelCount: channelCount)
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AudioLoaderError.conversionFailed("could not allocate \(file.length) frames")
        }
        try file.read(into: buffer)
        let mono = try selectChannel(buffer, channel: channel)
        return try resample(mono, from: format.sampleRate)
    }

    private static func selectChannel(_ buffer: AVAudioPCMBuffer, channel: Channel) throws -> [Float] {
        guard let data = buffer.floatChannelData else {
            throw AudioLoaderError.conversionFailed("no Float32 channel data")
        }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        switch channel {
        case .left:
            return Array(UnsafeBufferPointer(start: data[0], count: frames))
        case .right:
            return Array(UnsafeBufferPointer(start: data[1], count: frames))
        case .mix:
            var mixed = [Float](repeating: 0, count: frames)
            for index in 0..<channelCount {
                let samples = UnsafeBufferPointer(start: data[index], count: frames)
                for frame in 0..<frames { mixed[frame] += samples[frame] }
            }
            let scale = 1 / Float(channelCount)
            return mixed.map { $0 * scale }
        }
    }

    private static func resample(_ samples: [Float], from sampleRate: Double) throws -> [Float] {
        if sampleRate == targetSampleRate { return samples }
        guard
            let inputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: targetSampleRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
            let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
            let output = AVAudioPCMBuffer(
                pcmFormat: outputFormat,
                frameCapacity: AVAudioFrameCount(Double(samples.count) * targetSampleRate / sampleRate) + 4096)
        else {
            throw AudioLoaderError.conversionFailed("could not create the converter")
        }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            input.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        let supplier = InputSupplier(buffer: input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            supplier.next(outStatus)
        }
        if status == .error {
            throw AudioLoaderError.conversionFailed(error?.localizedDescription ?? "unknown error")
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    /// Hands the whole buffer to the converter once, then signals the end of the stream.
    private final class InputSupplier: @unchecked Sendable {
        private let buffer: AVAudioPCMBuffer
        private var supplied = false

        init(buffer: AVAudioPCMBuffer) { self.buffer = buffer }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            if supplied {
                status.pointee = .endOfStream
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
    }
}
