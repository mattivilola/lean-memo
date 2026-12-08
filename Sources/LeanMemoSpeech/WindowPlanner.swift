// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Accelerate

/// Decides where a channel is cut into windows and which windows are too quiet to transcribe.
public struct WindowPlanner: Sendable {
    public var maxWindowSamples: Int
    public var searchSamples: Int
    public var frameSamples: Int
    /// A window whose peak is below this linear level is silent. 0.001 is −60 dBFS.
    public var silencePeak: Float

    public init(
        maxWindowSamples: Int = 5 * 60 * SessionAudioReader.sampleRate,
        searchSamples: Int = 20 * SessionAudioReader.sampleRate,
        frameSamples: Int = SessionAudioReader.sampleRate / 10,
        silencePeak: Float = 0.001
    ) {
        self.maxWindowSamples = maxWindowSamples
        self.searchSamples = searchSamples
        self.frameSamples = frameSamples
        self.silencePeak = silencePeak
    }

    /// The length of the next window at the start of `samples`. The caller supplies at least
    /// `maxWindowSamples` unless `endOfInput` is true. A window ends at the middle of the quietest frame in the
    /// last `searchSamples` before the limit, or at the limit when every frame there is equally loud.
    public func windowLength(in samples: [Float], endOfInput: Bool) -> Int {
        if endOfInput, samples.count <= maxWindowSamples { return samples.count }
        let limit = min(samples.count, maxWindowSamples)
        let searchStart = max(0, limit - searchSamples)
        let frameLevels: [Float] = samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return [] }
            return stride(from: searchStart, through: limit - frameSamples, by: frameSamples).map { start in
                var rms: Float = 0
                vDSP_rmsqv(base + start, 1, &rms, vDSP_Length(frameSamples))
                return rms
            }
        }
        guard let loudest = frameLevels.max(), let quietest = frameLevels.min(), quietest < loudest,
            let frame = frameLevels.lastIndex(of: quietest)
        else { return limit }
        return searchStart + frame * frameSamples + frameSamples / 2
    }

    public func isSilent(_ samples: ArraySlice<Float>) -> Bool {
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return true }
            var peak: Float = 0
            vDSP_maxmgv(base, 1, &peak, vDSP_Length(buffer.count))
            return peak < silencePeak
        }
    }
}
