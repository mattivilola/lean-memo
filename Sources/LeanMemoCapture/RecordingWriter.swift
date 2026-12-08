// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import CoreMedia
import Foundation
import Synchronization

/// Writer thread: drains the ring every 50 ms, converts the aggregate's rate to 24 kHz and appends to a
/// fragmented AAC `.m4a`. The real-time callback never touches this code.
final class RecordingWriter: @unchecked Sendable {
    static let outputRate = 24_000.0
    private static let chunkFrames = 8192

    private struct Conversion {
        let inputRate: Double
        let converter: AVAudioConverter
        let input: AVAudioPCMBuffer
        let output: AVAudioPCMBuffer
        let inputSamples: UnsafeMutablePointer<Float>
    }

    private let ring: FrameRing
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let onFailure: @Sendable (RecorderError) -> Void
    private let framesWritten = Atomic<Int>(0)
    private let stopRequested = Atomic<Bool>(false)
    private let lock = NSLock()
    private var conversion: Conversion
    private var failure: RecorderError?
    private var skippedFrames = 0
    private var isFinished = false
    private var completions: [@Sendable () -> Void] = []

    /// Opens the file and starts the thread. `onFailure` is called once, from the writer thread.
    init(
        url: URL, ring: FrameRing, inputRate: Double, onFailure: @escaping @Sendable (RecorderError) -> Void
    ) throws(RecorderError) {
        self.ring = ring
        self.onFailure = onFailure
        do {
            conversion = try Self.makeConversion(inputRate: inputRate)
            writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
            writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
            input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: Self.outputRate,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 48_000,
                ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? Failure.message("cannot start writing") }
            writer.startSession(atSourceTime: .zero)
        } catch {
            throw .writerFailed(Self.describe(error))
        }
        let thread = Thread { [self] in run() }
        thread.name = "com.mattivilola.leanmemo.capture.writer"
        thread.qualityOfService = .utility
        thread.start()
    }

    var duration: TimeInterval { Double(framesWritten.load(ordering: .relaxed)) / Self.outputRate }
    var skipped: Int { lock.withLock { skippedFrames } }
    var currentFailure: RecorderError? { lock.withLock { failure } }

    /// Writes what is queued in the ring, then switches to a converter for `inputRate`.
    /// Call only while nothing produces into the ring.
    func reconfigure(inputRate: Double) throws(RecorderError) {
        lock.lock()
        defer { lock.unlock() }
        guard failure == nil, inputRate != conversion.inputRate else { return }
        do {
            try drain()
            conversion = try Self.makeConversion(inputRate: inputRate)
        } catch {
            throw .writerFailed(Self.describe(error))
        }
    }

    /// Asks the thread to drain, finalise the file and stop. `completion` runs once the file is closed.
    func finish(completion: (@Sendable () -> Void)? = nil) {
        lock.lock()
        if isFinished {
            lock.unlock()
            completion?()
            return
        }
        if let completion { completions.append(completion) }
        lock.unlock()
        stopRequested.store(true, ordering: .releasing)
    }

    func finish() async {
        await withCheckedContinuation { continuation in
            finish { continuation.resume() }
        }
    }

    private func run() {
        while !stopRequested.load(ordering: .acquiring) {
            guard lock.withLock({ attempt { try drain() } }) else { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        if currentFailure == nil { _ = lock.withLock { attempt { try drain() } } }
        if writer.status == .writing {
            input.markAsFinished()
            writer.finishWriting { [self] in
                if writer.status == .failed { fail(Failure.message(writer.error?.localizedDescription ?? "unknown error")) }
                close()
            }
        } else {
            close()
        }
    }

    private func close() {
        lock.lock()
        isFinished = true
        let pending = completions
        completions = []
        lock.unlock()
        for completion in pending { completion() }
    }

    /// Runs `work` and records its failure. Call with the lock held.
    private func attempt(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            recordFailure(Self.describe(error))
            return false
        }
    }

    private func fail(_ error: any Error) {
        lock.lock()
        defer { lock.unlock() }
        recordFailure(Self.describe(error))
    }

    private func recordFailure(_ message: String) {
        guard failure == nil else { return }
        let error = RecorderError.writerFailed(message)
        failure = error
        onFailure(error)
    }

    /// Call with the lock held.
    private func drain() throws {
        while true {
            let frames = ring.read(into: conversion.inputSamples, maxFrames: Self.chunkFrames)
            if frames == 0 { return }
            conversion.input.frameLength = AVAudioFrameCount(frames)
            var supplied = false
            var conversionError: NSError?
            let status = conversion.converter.convert(to: conversion.output, error: &conversionError) { [conversion] _, outStatus in
                if supplied {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                outStatus.pointee = .haveData
                return conversion.input
            }
            if status == .error { throw conversionError ?? Failure.message("sample rate conversion failed") }
            if conversion.output.frameLength > 0 { try append(conversion.output) }
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) throws {
        if writer.status == .failed { throw writer.error ?? Failure.message("writer failed") }
        guard input.isReadyForMoreMediaData else {
            skippedFrames += Int(buffer.frameLength)
            return
        }
        let written = framesWritten.load(ordering: .relaxed)
        let sample = try Self.sampleBuffer(from: buffer, presentationTime: CMTime(value: CMTimeValue(written), timescale: Int32(Self.outputRate)))
        guard input.append(sample) else { throw writer.error ?? Failure.message("cannot append audio") }
        framesWritten.store(written + Int(buffer.frameLength), ordering: .relaxed)
    }

    private enum Failure: Error {
        case message(String)
    }

    private static func describe(_ error: any Error) -> String {
        if case Failure.message(let message) = error { return message }
        if let error = error as? CoreAudioError { return error.description }
        return error.localizedDescription
    }

    private static func makeConversion(inputRate: Double) throws -> Conversion {
        guard inputRate > 0,
            let inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputRate, channels: 2, interleaved: true),
            let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: outputRate, channels: 2, interleaved: true),
            let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else { throw Failure.message("unsupported sample rate \(inputRate)") }
        let outputCapacity = AVAudioFrameCount(Double(chunkFrames) * outputRate / inputRate) + 1024
        guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(chunkFrames)),
            let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity),
            let samples = input.floatChannelData?[0]
        else { throw Failure.message("cannot allocate conversion buffers") }
        return Conversion(inputRate: inputRate, converter: converter, input: input, output: output, inputSamples: samples)
    }

    private static func sampleBuffer(from buffer: AVAudioPCMBuffer, presentationTime: CMTime) throws -> CMSampleBuffer {
        var sample: CMSampleBuffer?
        try check(
            CMAudioSampleBufferCreateWithPacketDescriptions(
                allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                refcon: nil, formatDescription: buffer.format.formatDescription,
                sampleCount: CMItemCount(buffer.frameLength), presentationTimeStamp: presentationTime,
                packetDescriptions: nil, sampleBufferOut: &sample), "create sample buffer")
        guard let sample else { throw Failure.message("sample buffer missing") }
        try check(
            CMSampleBufferSetDataBufferFromAudioBufferList(
                sample, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
                flags: 0, bufferList: buffer.audioBufferList), "copy samples into sample buffer")
        return sample
    }
}
