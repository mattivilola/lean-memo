// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreAudio
import Darwin
import Foundation
import LeanMemoCore

/// Reports which other processes currently use a microphone, driven only by Core Audio property listeners.
@MainActor
public final class AudioProcessMonitor {
    public private(set) var micClients: Set<AudioClient> = []

    private let onChange: @MainActor (Set<AudioClient>) -> Void
    private let listeners = ListenerSet()
    private var watched: Set<AudioObjectID> = []
    private var isStarted = false

    public init(onChange: @escaping @MainActor (Set<AudioClient>) -> Void) {
        self.onChange = onChange
    }

    isolated deinit {
        listeners.removeAll()
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        listeners.add(to: .system, propertyAddress(kAudioHardwarePropertyProcessObjectList)) { [weak self] in
            self?.reconcile()
        }
        reconcile()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        listeners.removeAll()
        watched = []
        micClients = []
    }

    private func reconcile() {
        let current = Set((try? AudioProcesses.objectIDs()) ?? [])
        for object in current.subtracting(watched) {
            // Process objects publish device changes per scope; IsRunningInput itself never notifies.
            let address = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyDevices, mScope: kAudioObjectPropertyScopeWildcard,
                mElement: kAudioObjectPropertyElementWildcard)
            listeners.add(to: object, address) { [weak self] in self?.recompute() }
        }
        for object in watched.subtracting(current) {
            listeners.remove(from: object)
        }
        watched = current
        recompute()
    }

    private func recompute() {
        let ownPID = getpid()
        var clients: Set<AudioClient> = []
        for object in watched where AudioProcesses.isRunningInput(object) {
            guard let pid = AudioProcesses.pid(object), pid != ownPID else { continue }
            let bundleID = BundleIdentifierResolver.resolve(
                executablePath: AudioProcesses.executablePath(pid: pid),
                reportedID: AudioProcesses.reportedBundleID(object),
                bundleIdentifier: BundleIdentifierResolver.infoPlistBundleIdentifier(atPath:))
            clients.insert(AudioClient(pid: pid, bundleID: bundleID))
        }
        guard clients != micClients else { return }
        micClients = clients
        onChange(clients)
    }
}
