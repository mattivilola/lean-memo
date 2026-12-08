// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation

public enum SessionAudioError: Error, Equatable, Sendable {
    /// The file is missing or no audio decoder can open it.
    case unreadableFile(path: String)
    /// The file opens but holds no audio.
    case noAudio(path: String)
    case trackUnavailable(TranscriptTrack)
    case conversionFailed(String)
}

/// Opens a session recording and decodes one channel at a time to 16 kHz mono, in bounded pieces.
/// Channel 0 is the microphone and channel 1 is the system audio; a mono file holds the microphone only.
public struct SessionAudioReader: Sendable {
    public static let sampleRate = 16_000

    public let url: URL
    public let duration: TimeInterval
    public let tracks: [TranscriptTrack]
    private let sourceRate: Double

    public init(url: URL) throws {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw SessionAudioError.unreadableFile(path: url.path)
        }
        let channels = Int(file.processingFormat.channelCount)
        guard file.length > 0, channels > 0 else { throw SessionAudioError.noAudio(path: url.path) }
        self.url = url
        self.sourceRate = file.processingFormat.sampleRate
        self.duration = Double(file.length) / file.processingFormat.sampleRate
        self.tracks = channels > 1 ? [.microphone, .system] : [.microphone]
    }

    public func channelReader(for track: TranscriptTrack, framesPerPiece: Int = 32_768) throws -> ChannelReader {
        guard let channel = tracks.firstIndex(of: track) else { throw SessionAudioError.trackUnavailable(track) }
        return try ChannelReader(url: url, channel: channel, sourceRate: sourceRate, framesPerPiece: framesPerPiece)
    }

    /// Reads one channel front to back. Not thread-safe: use it from one task.
    public final class ChannelReader {
        private let file: AVAudioFile
        private let channel: Int
        private let input: AVAudioPCMBuffer
        private let output: AVAudioPCMBuffer
        private let converter: AVAudioConverter?
        private var finished = false

        fileprivate init(url: URL, channel: Int, sourceRate: Double, framesPerPiece: Int) throws {
            do {
                file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            } catch {
                throw SessionAudioError.unreadableFile(path: url.path)
            }
            self.channel = channel
            let target = Double(SessionAudioReader.sampleRate)
            guard
                let inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
                let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: target, channels: 1, interleaved: false),
                let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(framesPerPiece)),
                let output = AVAudioPCMBuffer(
                    pcmFormat: outputFormat,
                    frameCapacity: AVAudioFrameCount((Double(framesPerPiece) * target / sourceRate).rounded(.up)) + 1024
                )
            else { throw SessionAudioError.conversionFailed("could not allocate the audio buffers") }
            self.input = input
            self.output = output
            if sourceRate == target {
                converter = nil
            } else if let converter = AVAudioConverter(from: inputFormat, to: outputFormat) {
                self.converter = converter
            } else {
                throw SessionAudioError.conversionFailed("could not create the sample-rate converter")
            }
        }

        /// The next piece of samples, or nil at the end of the file. A piece can be empty while the converter fills up.
        public func nextPiece() throws -> [Float]? {
            guard !finished else { return nil }
            let frames = file.framePosition < file.length ? try readSourceFrames() : 0
            if frames == 0 { finished = true }
            return try convert(frames: frames, endOfStream: frames == 0)
        }

        private func readSourceFrames() throws -> Int {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: input.frameCapacity) else {
                throw SessionAudioError.conversionFailed("could not allocate the read buffer")
            }
            do { try file.read(into: buffer) } catch { throw SessionAudioError.conversionFailed(error.localizedDescription) }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let source = buffer.floatChannelData, let destination = input.floatChannelData else { return 0 }
            destination[0].update(from: source[channel], count: frames)
            input.frameLength = AVAudioFrameCount(frames)
            return frames
        }

        private func convert(frames: Int, endOfStream: Bool) throws -> [Float] {
            guard let converter else {
                guard frames > 0, let data = input.floatChannelData else { return [] }
                return Array(UnsafeBufferPointer(start: data[0], count: frames))
            }
            output.frameLength = 0
            var pending = frames > 0
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { [input] _, status in
                if pending {
                    pending = false
                    status.pointee = .haveData
                    return input
                }
                status.pointee = endOfStream ? .endOfStream : .noDataNow
                return nil
            }
            if status == .error { throw SessionAudioError.conversionFailed(error?.localizedDescription ?? "unknown error") }
            guard let data = output.floatChannelData else { return [] }
            return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
        }
    }
}
