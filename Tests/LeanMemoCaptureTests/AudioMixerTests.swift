// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreAudio
import Testing
@testable import LeanMemoCapture

@Suite struct AudioMixerTests {
    @Test func takesMicrophoneChannelZeroAndAveragesTheSystemChannels() {
        let mic: [Float] = [0.5, 9, -0.25, 9]
        let system: [Float] = [0.2, 0.4, -0.6, -0.2]
        var output = [Float](repeating: 0, count: 4)
        let peaks = AudioMixer.mix(
            microphone: mic, microphoneChannels: 2, system: system, systemChannels: 2,
            frames: 2, muteMicrophone: false, output: &output)
        #expect(output[0] == 0.5)
        #expect(output[1] ≈ 0.3)
        #expect(output[2] == -0.25)
        #expect(output[3] ≈ -0.4)
        #expect(peaks.microphone == 0.5)
        #expect(peaks.system ≈ 0.4)
    }

    @Test func mutedMicrophoneIsSilentAndSystemContinues() {
        var output = [Float](repeating: 1, count: 4)
        let peaks = AudioMixer.mix(
            microphone: [0.9, 0.9], microphoneChannels: 1, system: [0.5, 0.5, 0.5, 0.5], systemChannels: 2,
            frames: 2, muteMicrophone: true, output: &output)
        #expect(output == [0, 0.5, 0, 0.5])
        #expect(peaks.microphone == 0)
        #expect(peaks.system == 0.5)
    }

    @Test func processWritesToTheRingHonouringPauseAndMute() {
        let state = CaptureState()
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { list.unsafeMutablePointer.deallocate() }
        var mic: [Float] = [0.5, -0.75, 0.25]
        var system: [Float] = [0.1, 0.3, 0.2, 0.2, -0.1, -0.1]
        mic.withUnsafeMutableBytes { micBytes in
            system.withUnsafeMutableBytes { systemBytes in
                list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(micBytes.count), mData: micBytes.baseAddress)
                list[1] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(systemBytes.count), mData: systemBytes.baseAddress)

                state.process(list.unsafePointer, systemBuffer: 1)
                #expect(state.levels.microphone == 0.75)
                #expect(state.levels.system ≈ 0.2)
                #expect(state.takeSystemPeak() ≈ 0.2)
                #expect(state.takeSystemPeak() == 0)

                state.isPaused = true
                #expect(state.levels.microphone == 0)
                state.process(list.unsafePointer, systemBuffer: 1)

                state.isPaused = false
                state.isMuted = true
                state.process(list.unsafePointer, systemBuffer: 1)
                #expect(state.levels.microphone == 0)
            }
        }
        let output = state.ring.read(maxFrames: 6)
        #expect(output.count == 12)
        #expect(output[0] == 0.5)
        #expect(output[2] == -0.75)
        #expect(output[6] == 0)
        #expect(output[8] == 0)
        #expect(output[9] ≈ 0.2)
    }

    @Test func ignoresBufferListsWithoutASystemBuffer() {
        let state = CaptureState()
        let list = AudioBufferList.allocate(maximumBuffers: 1)
        defer { list.unsafeMutablePointer.deallocate() }
        list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil)
        state.process(list.unsafePointer, systemBuffer: 1)
        #expect(state.ring.dropped == 0)
        #expect(state.ring.read(maxFrames: 1).isEmpty)
    }
}

infix operator ≈: ComparisonPrecedence

func ≈ (lhs: Float, rhs: Float) -> Bool { abs(lhs - rhs) < 1e-6 }
