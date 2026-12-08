// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreAudio
import Synchronization

/// State shared between the real-time audio callback, the writer thread and the main actor.
/// Everything the callback touches is an atomic, the ring or the preallocated scratch buffer.
final class CaptureState: @unchecked Sendable {
    private static let scratchFrames = 8192

    let ring = FrameRing(minimumCapacity: 1 << 20)
    private let muted = Atomic<Bool>(false)
    private let paused = Atomic<Bool>(false)
    private let microphoneLevelBits = Atomic<UInt32>(0)
    private let systemLevelBits = Atomic<UInt32>(0)
    private let systemPeakBits = Atomic<UInt32>(0)
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames * 2)

    init() { scratch.initialize(repeating: 0, count: Self.scratchFrames * 2) }

    deinit { scratch.deallocate() }

    var isMuted: Bool {
        get { muted.load(ordering: .relaxed) }
        set { muted.store(newValue, ordering: .relaxed) }
    }

    var isPaused: Bool {
        get { paused.load(ordering: .relaxed) }
        set {
            paused.store(newValue, ordering: .relaxed)
            if newValue {
                microphoneLevelBits.store(0, ordering: .relaxed)
                systemLevelBits.store(0, ordering: .relaxed)
            }
        }
    }

    var levels: (microphone: Float, system: Float) {
        (
            Float(bitPattern: microphoneLevelBits.load(ordering: .relaxed)),
            Float(bitPattern: systemLevelBits.load(ordering: .relaxed))
        )
    }

    /// Highest system-audio sample since the previous call.
    func takeSystemPeak() -> Float {
        Float(bitPattern: systemPeakBits.exchange(0, ordering: .relaxed))
    }

    /// Real-time context: no allocation, no locks, no logging.
    /// Buffer `systemBuffer` holds the tap; buffer 0 holds the microphone.
    func process(_ input: UnsafePointer<AudioBufferList>, systemBuffer: Int) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard buffers.count > systemBuffer, systemBuffer > 0, !isPaused else { return }
        let mic = buffers[0]
        let system = buffers[systemBuffer]
        let micChannels = Int(mic.mNumberChannels)
        let systemChannels = Int(system.mNumberChannels)
        guard micChannels > 0, systemChannels > 0,
            let micData = mic.mData?.assumingMemoryBound(to: Float.self),
            let systemData = system.mData?.assumingMemoryBound(to: Float.self)
        else { return }
        let frames = min(
            Int(mic.mDataByteSize) / (MemoryLayout<Float>.size * micChannels),
            Int(system.mDataByteSize) / (MemoryLayout<Float>.size * systemChannels))
        let muteMicrophone = isMuted
        var peaks = AudioMixer.Peaks()
        var done = 0
        while done < frames {
            let count = min(frames - done, Self.scratchFrames)
            let block = AudioMixer.mix(
                microphone: micData + done * micChannels, microphoneChannels: micChannels,
                system: systemData + done * systemChannels, systemChannels: systemChannels,
                frames: count, muteMicrophone: muteMicrophone, output: scratch)
            ring.write(scratch, frames: count)
            peaks.microphone = max(peaks.microphone, block.microphone)
            peaks.system = max(peaks.system, block.system)
            done += count
        }
        microphoneLevelBits.store(peaks.microphone.bitPattern, ordering: .relaxed)
        systemLevelBits.store(peaks.system.bitPattern, ordering: .relaxed)
        raiseSystemPeak(to: peaks.system)
    }

    private func raiseSystemPeak(to peak: Float) {
        var current = systemPeakBits.load(ordering: .relaxed)
        while peak > Float(bitPattern: current) {
            let (exchanged, original) = systemPeakBits.compareExchange(
                expected: current, desired: peak.bitPattern, ordering: .relaxed)
            if exchanged { return }
            current = original
        }
    }
}
