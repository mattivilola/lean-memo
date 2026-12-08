// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreAudio
import Foundation

/// Core Audio property listeners that call back on the main queue, removable per object or all at once.
@MainActor
final class ListenerSet {
    private struct Entry {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private var entries: [Entry] = []

    func add(
        to object: AudioObjectID, _ address: AudioObjectPropertyAddress,
        handler: @escaping @MainActor () -> Void
    ) {
        var address = address
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return }
        entries.append(Entry(object: object, address: address, block: block))
    }

    func remove(from object: AudioObjectID) {
        entries.removeAll { entry in
            guard entry.object == object else { return false }
            var address = entry.address
            AudioObjectRemovePropertyListenerBlock(object, &address, .main, entry.block)
            return true
        }
    }

    func removeAll() {
        for entry in entries {
            var address = entry.address
            AudioObjectRemovePropertyListenerBlock(entry.object, &address, .main, entry.block)
        }
        entries = []
    }
}
