// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
import Testing

/// Hardware tests need a microphone, a speaker and the audio permissions, which CI does not have.
let audioHardwareTestsEnabled = ProcessInfo.processInfo.environment["LEANMEMO_AUDIO_TESTS"] == "1"

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

/// Plays a quiet tone through the default output until `stop()` or deinit.
final class QuietSound {
    private let process = Process()
    private let url: URL

    init(seconds: Double) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("leanmemo-tone-\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let frames = AVAudioFrameCount(seconds * 48_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try #require(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) {
            let time = Double(frame) / 48_000
            samples[frame] = Float(0.4 * sin(2 * .pi * 440 * time) + 0.3 * sin(2 * .pi * 660 * time))
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        process.arguments = ["-v", "0.15", url.path]
        try process.run()
    }

    func stop() {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: url)
    }

    deinit { stop() }
}

func temporaryRecordingURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("leanmemo-test-\(UUID().uuidString).m4a")
}

struct DecodedRecording {
    var left: [Float]
    var right: [Float]
    var sampleRate: Double

    func peak(of channel: [Float], from start: Double, to end: Double) -> Float {
        let range = max(0, Int(start * sampleRate))..<min(channel.count, Int(end * sampleRate))
        return channel[range].reduce(0) { max($0, abs($1)) }
    }
}

func decode(_ url: URL) throws -> DecodedRecording {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let capacity = AVAudioFrameCount(file.length)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity))
    try file.read(into: buffer)
    let channels = try #require(buffer.floatChannelData)
    let count = Int(buffer.frameLength)
    return DecodedRecording(
        left: Array(UnsafeBufferPointer(start: channels[0], count: count)),
        right: Array(UnsafeBufferPointer(start: channels[1], count: count)),
        sampleRate: file.processingFormat.sampleRate)
}

/// Child process that keeps the default microphone open, as a stand-in call app.
final class MicrophoneHolder {
    let process = Process()
    private let directory: URL

    init(seconds: Int) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("leanmemo-hold-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("hold.swift")
        try """
        import CoreAudio
        import Foundation
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        var proc: AudioDeviceIOProcID?
        AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, _, _, _, _ in }
        AudioDeviceStart(device, proc)
        Thread.sleep(forTimeInterval: \(seconds))
        AudioDeviceStop(device, proc)
        """.write(to: source, atomically: true, encoding: .utf8)
        let binary = directory.appendingPathComponent("hold")
        let compile = Process()
        compile.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compile.arguments = ["swiftc", "-O", source.path, "-o", binary.path]
        try compile.run()
        compile.waitUntilExit()
        guard compile.terminationStatus == 0 else { throw TestFailure(description: "compiling the helper failed") }
        process.executableURL = binary
        try process.run()
    }

    deinit {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("hold"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("hold.swift"))
        try? FileManager.default.removeItem(at: directory)
    }
}
