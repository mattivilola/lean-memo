// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreAudio
import Foundation

/// Stand-in call app: keeps the default input device running.
func holdMicrophone(seconds: Double) throws {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var device = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
        device != kAudioObjectUnknown
    else { throw ProbeError("no default input device") }
    var procID: AudioDeviceIOProcID?
    guard AudioDeviceCreateIOProcIDWithBlock(&procID, device, nil, { _, _, _, _, _ in }) == noErr,
        let procID, AudioDeviceStart(device, procID) == noErr
    else { throw ProbeError("cannot start the input device") }
    print("hold-mic running, pid \(getpid())")
    Thread.sleep(forTimeInterval: seconds)
    AudioDeviceStop(device, procID)
    AudioDeviceDestroyIOProcID(device, procID)
    print("hold-mic stopped")
}

struct ProbeError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }
}
