// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreAudio
import Darwin
import Foundation

struct CoreAudioError: Error, CustomStringConvertible {
    let status: OSStatus
    let operation: String

    var description: String {
        "\(operation) failed with OSStatus \(status) (\(fourCharacterCode(UInt32(bitPattern: status))))"
    }
}

func fourCharacterCode(_ value: UInt32) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((value >> $0) & 0xFF) }
    return bytes.allSatisfy { $0 >= 0x20 && $0 < 0x7F } ? String(decoding: bytes, as: UTF8.self) : "-"
}

func check(_ status: OSStatus, _ operation: @autoclosure () -> String) throws {
    guard status == noErr else { throw CoreAudioError(status: status, operation: operation()) }
}

func propertyAddress(
    _ selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    func value<T: BitwiseCopyable>(
        _ address: AudioObjectPropertyAddress, initial: T, qualifier: [UInt8] = []
    ) throws -> T {
        var address = address
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        try qualifier.withUnsafeBytes { raw in
            try check(
                AudioObjectGetPropertyData(self, &address, UInt32(raw.count), raw.baseAddress, &size, &result),
                "get property \(fourCharacterCode(address.mSelector))")
        }
        return result
    }

    func array<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, of type: T.Type) throws -> [T] {
        var address = address
        var size: UInt32 = 0
        try check(
            AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size),
            "get size of property \(fourCharacterCode(address.mSelector))")
        let count = Int(size) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        var status: OSStatus = noErr
        let result = [T](unsafeUninitializedCapacity: count) { buffer, initialized in
            var byteSize = size
            guard let base = buffer.baseAddress else {
                initialized = 0
                return
            }
            status = AudioObjectGetPropertyData(self, &address, 0, nil, &byteSize, base)
            initialized = status == noErr ? Int(byteSize) / MemoryLayout<T>.stride : 0
        }
        try check(status, "get property \(fourCharacterCode(address.mSelector))")
        return result
    }

    func string(_ address: AudioObjectPropertyAddress) throws -> String {
        var address = address
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value),
            "get string property \(fourCharacterCode(address.mSelector))")
        return (value?.takeRetainedValue() as String?) ?? ""
    }
}

enum Devices {
    static func defaultInput() throws -> AudioObjectID {
        try AudioObjectID.system.value(propertyAddress(kAudioHardwarePropertyDefaultInputDevice), initial: AudioObjectID.unknown)
    }

    static func uid(_ device: AudioObjectID) throws -> String {
        try device.string(propertyAddress(kAudioDevicePropertyDeviceUID))
    }

    static func nominalSampleRate(_ device: AudioObjectID) throws -> Double {
        try device.value(propertyAddress(kAudioDevicePropertyNominalSampleRate), initial: 0.0)
    }

    static func inputStreams(_ device: AudioObjectID) throws -> [AudioStreamID] {
        try device.array(
            propertyAddress(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput), of: AudioStreamID.self)
    }
}

enum AudioProcesses {
    static func objectIDs() throws -> [AudioObjectID] {
        try AudioObjectID.system.array(propertyAddress(kAudioHardwarePropertyProcessObjectList), of: AudioObjectID.self)
    }

    static func objectID(forPID pid: pid_t) throws -> AudioObjectID {
        try AudioObjectID.system.value(
            propertyAddress(kAudioHardwarePropertyTranslatePIDToProcessObject),
            initial: AudioObjectID.unknown,
            qualifier: withUnsafeBytes(of: pid) { Array($0) })
    }

    static func isRunningInput(_ process: AudioObjectID) -> Bool {
        flag(process, kAudioProcessPropertyIsRunningInput)
    }

    static func isRunningOutput(_ process: AudioObjectID) -> Bool {
        flag(process, kAudioProcessPropertyIsRunningOutput)
    }

    static func pid(_ process: AudioObjectID) -> pid_t? {
        try? process.value(propertyAddress(kAudioProcessPropertyPID), initial: pid_t(0))
    }

    static func reportedBundleID(_ process: AudioObjectID) -> String? {
        try? process.string(propertyAddress(kAudioProcessPropertyBundleID))
    }

    static func executablePath(pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self) : nil
    }

    private static func flag(_ process: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        ((try? process.value(propertyAddress(selector), initial: UInt32(0))) ?? 0) != 0
    }
}
