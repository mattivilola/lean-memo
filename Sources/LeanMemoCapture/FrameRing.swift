// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Synchronization

/// Single-producer single-consumer ring of interleaved stereo float frames. The producer is the
/// real-time audio callback (no locks, no allocation); the consumer is the writer thread.
final class FrameRing: @unchecked Sendable {
    private let storage: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let writeIndex = Atomic<Int>(0)
    private let readIndex = Atomic<Int>(0)
    private let droppedFrames = Atomic<Int>(0)

    /// `minimumCapacity` is in frames; the capacity is rounded up to a power of two.
    init(minimumCapacity: Int) {
        capacity = 1 << (Int.bitWidth - (max(minimumCapacity, 2) - 1).leadingZeroBitCount)
        storage = .allocate(capacity: capacity * 2)
        storage.initialize(repeating: 0, count: capacity * 2)
    }

    deinit { storage.deallocate() }

    var dropped: Int { droppedFrames.load(ordering: .relaxed) }

    /// Producer only. Drops the whole block, and counts it, when it does not fit.
    func write(_ source: UnsafePointer<Float>, frames: Int) {
        let write = writeIndex.load(ordering: .relaxed)
        let read = readIndex.load(ordering: .acquiring)
        guard capacity - (write - read) >= frames else {
            droppedFrames.add(frames, ordering: .relaxed)
            return
        }
        for frame in 0..<frames {
            let slot = ((write + frame) & (capacity - 1)) * 2
            storage[slot] = source[frame * 2]
            storage[slot + 1] = source[frame * 2 + 1]
        }
        writeIndex.store(write + frames, ordering: .releasing)
    }

    /// Consumer only. Returns the number of frames copied.
    func read(into destination: UnsafeMutablePointer<Float>, maxFrames: Int) -> Int {
        let read = readIndex.load(ordering: .relaxed)
        let available = writeIndex.load(ordering: .acquiring) - read
        let count = min(available, maxFrames)
        for frame in 0..<count {
            let slot = ((read + frame) & (capacity - 1)) * 2
            destination[frame * 2] = storage[slot]
            destination[frame * 2 + 1] = storage[slot + 1]
        }
        readIndex.store(read + count, ordering: .releasing)
        return count
    }
}
