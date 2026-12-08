// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreAudio
import Foundation

/// One private aggregate device (an input sub-device plus a global process tap that excludes this
/// process) driven by a single IOProc that feeds `CaptureState`.
///
/// The aggregate lists the sub-device streams first and the tap streams after them, so the tap's
/// buffer index equals the number of streams the input device itself has.
final class CaptureSession {
    struct Configuration: Equatable {
        var inputUID: String
        var sampleRate: Double
        var streamChannels: [Int]
        var systemBuffer: Int

        init(aggregate: AudioObjectID, inputDevice: AudioObjectID, inputUID: String) throws {
            self.inputUID = inputUID
            sampleRate = try Devices.nominalSampleRate(aggregate)
            let streams = try Devices.inputStreams(aggregate)
            streamChannels = try streams.map { stream in
                let format = try stream.value(
                    propertyAddress(kAudioStreamPropertyVirtualFormat), initial: AudioStreamBasicDescription())
                let isPackedFloat =
                    format.mFormatID == kAudioFormatLinearPCM && format.mBitsPerChannel == 32
                    && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
                    && format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
                guard isPackedFloat else {
                    throw CoreAudioError(status: -1, operation: "use unsupported aggregate stream format")
                }
                return Int(format.mChannelsPerFrame)
            }
            systemBuffer = try Devices.inputStreams(inputDevice).count
            guard sampleRate > 0, systemBuffer > 0, streamChannels.count > systemBuffer else {
                throw CoreAudioError(status: -1, operation: "find microphone and system audio streams")
            }
        }
    }

    private let inputDevice: AudioObjectID
    private(set) var configuration: Configuration
    private(set) var aggregateID = AudioObjectID.unknown
    private var tapID = AudioObjectID.unknown
    private var ioProcID: AudioDeviceIOProcID?
    private var isRunning = false
    private let ioQueue: DispatchQueue

    /// Creates the tap, the aggregate device and the IOProc; nothing runs until `start()`.
    init(inputDevice: AudioObjectID, state: CaptureState) throws(RecorderError) {
        self.inputDevice = inputDevice
        let inputUID: String
        let ownProcess: AudioObjectID
        do {
            inputUID = try Devices.uid(inputDevice)
            ownProcess = try AudioProcesses.objectID(forPID: getpid())
        } catch {
            throw .noInputDevice
        }
        guard ownProcess != .unknown else { throw .tapCreationFailed("own audio process object not found") }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [ownProcess])
        description.name = "Lean Memo recording tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Lean Memo recording",
            kAudioAggregateDeviceUIDKey: "com.mattivilola.leanmemo.capture.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: inputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: inputUID]],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]

        let queue = DispatchQueue(label: "com.mattivilola.leanmemo.capture.io", qos: .userInteractive)
        var tap = AudioObjectID.unknown
        var device = AudioObjectID.unknown
        var proc: AudioDeviceIOProcID?
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), "create process tap")
        } catch {
            throw .tapCreationFailed("\(error)")
        }
        do {
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device), "create aggregate device")
            let configuration = try Configuration(aggregate: device, inputDevice: inputDevice, inputUID: inputUID)
            let systemBuffer = configuration.systemBuffer
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, _, _, _ in
                    state.process(input, systemBuffer: systemBuffer)
                }, "create IOProc")
            self.configuration = configuration
        } catch {
            Self.destroy(ioProc: proc, aggregate: device, tap: tap)
            throw .aggregateCreationFailed("\(error)")
        }
        ioQueue = queue
        tapID = tap
        aggregateID = device
        ioProcID = proc
    }

    deinit { stop() }

    func start() throws(RecorderError) {
        do {
            try check(AudioDeviceStart(aggregateID, ioProcID), "start aggregate device")
            isRunning = true
        } catch {
            throw .aggregateCreationFailed("\(error)")
        }
    }

    /// Idempotent. Order: stop IOProc, destroy IOProc id, destroy aggregate, destroy tap.
    func stop() {
        if isRunning, let ioProcID { AudioDeviceStop(aggregateID, ioProcID) }
        isRunning = false
        Self.destroy(ioProc: ioProcID, aggregate: aggregateID, tap: tapID)
        ioProcID = nil
        aggregateID = .unknown
        tapID = .unknown
    }

    /// The configuration the aggregate has right now, which differs from `configuration` after a
    /// sample-rate or stream-format change.
    func liveConfiguration() throws -> Configuration {
        try Configuration(aggregate: aggregateID, inputDevice: inputDevice, inputUID: configuration.inputUID)
    }

    var inputStreams: [AudioStreamID] { (try? Devices.inputStreams(aggregateID)) ?? [] }

    private static func destroy(ioProc: AudioDeviceIOProcID?, aggregate: AudioObjectID, tap: AudioObjectID) {
        if aggregate != .unknown {
            if let ioProc { AudioDeviceDestroyIOProcID(aggregate, ioProc) }
            AudioHardwareDestroyAggregateDevice(aggregate)
        }
        if tap != .unknown { AudioHardwareDestroyProcessTap(tap) }
    }
}
