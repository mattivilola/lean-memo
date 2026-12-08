// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCapture

extension FrameRing {
    func write(_ samples: [Float], frames: Int) {
        samples.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress { write(base, frames: frames) }
        }
    }

    func read(maxFrames: Int) -> [Float] {
        var output = [Float](repeating: 0, count: maxFrames * 2)
        let count = output.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress.map { read(into: $0, maxFrames: maxFrames) } ?? 0
        }
        return Array(output.prefix(count * 2))
    }
}

@Suite struct FrameRingTests {
    private func frames(_ range: Range<Int>) -> [Float] {
        range.flatMap { [Float($0), Float(-$0)] }
    }

    @Test func capacityIsRoundedUpToAPowerOfTwo() {
        let ring = FrameRing(minimumCapacity: 5)
        let block = frames(0..<8)
        ring.write(block, frames: 8)
        #expect(ring.dropped == 0)
        ring.write(block, frames: 1)
        #expect(ring.dropped == 1)
    }

    @Test func readsBackWhatWasWrittenAcrossTheWraparound() {
        let ring = FrameRing(minimumCapacity: 8)
        var next = 0
        for round in 0..<20 {
            let count = 3 + round % 4
            let block = frames(next..<next + count)
            ring.write(block, frames: count)
            let output = ring.read(maxFrames: 8)
            #expect(output.count == count * 2)
            #expect(output == block)
            next += count
        }
        #expect(ring.dropped == 0)
    }

    @Test func countsDroppedFramesAndKeepsTheQueuedOnes() {
        let ring = FrameRing(minimumCapacity: 8)
        let first = frames(0..<6)
        let second = frames(6..<12)
        ring.write(first, frames: 6)
        ring.write(second, frames: 6)
        #expect(ring.dropped == 6)
        #expect(ring.read(maxFrames: 16) == first)
    }

    @Test func producerAndConsumerOnSeparateThreadsLoseNothing() {
        let ring = FrameRing(minimumCapacity: 256)
        let total = 300_000
        let finished = DispatchSemaphore(value: 0)
        let result = ResultBox<(consumed: Int, outOfOrder: Bool)>((0, false))

        DispatchQueue.global().async {
            var next = 0
            var block: [Float] = []
            while next < total {
                let count = min(1 + (next * 7) % 61, total - next)
                block = frames(next..<next + count)
                let before = ring.dropped
                ring.write(block, frames: count)
                if ring.dropped == before { next += count }
            }
        }
        DispatchQueue.global().async {
            var expected = 0
            var outOfOrder = false
            while expected < total {
                let output = ring.read(maxFrames: 128)
                let read = output.count / 2
                for frame in 0..<read where output[frame * 2] != Float(expected + frame) || output[frame * 2 + 1] != Float(-(expected + frame)) {
                    outOfOrder = true
                }
                expected += read
            }
            result.set((expected, outOfOrder))
            finished.signal()
        }

        #expect(finished.wait(timeout: .now() + 30) == .success)
        let outcome = result.get()
        #expect(outcome.consumed == total)
        #expect(!outcome.outOfOrder)
    }
}

/// Minimal lock-protected box for passing a result out of a dispatch closure.
final class ResultBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func get() -> Value { lock.withLock { value } }
    func set(_ newValue: Value) { lock.withLock { value = newValue } }
}
