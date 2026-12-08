// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Real-time safe conversion of the aggregate device's input buffers to interleaved stereo
/// (left = microphone channel 0, right = average of the system-audio channels).
enum AudioMixer {
    struct Peaks {
        var microphone: Float = 0
        var system: Float = 0
    }

    /// Writes `frames` stereo frames to `output`. A muted microphone is written as silence, and its peak is 0.
    static func mix(
        microphone: UnsafePointer<Float>, microphoneChannels: Int,
        system: UnsafePointer<Float>, systemChannels: Int,
        frames: Int, muteMicrophone: Bool, output: UnsafeMutablePointer<Float>
    ) -> Peaks {
        var peaks = Peaks()
        let systemScale = 1 / Float(max(systemChannels, 1))
        for frame in 0..<frames {
            let mic = muteMicrophone ? 0 : microphone[frame * microphoneChannels]
            var sum: Float = 0
            for channel in 0..<systemChannels { sum += system[frame * systemChannels + channel] }
            let sys = sum * systemScale
            output[frame * 2] = mic
            output[frame * 2 + 1] = sys
            peaks.microphone = max(peaks.microphone, abs(mic))
            peaks.system = max(peaks.system, abs(sys))
        }
        return peaks
    }
}
