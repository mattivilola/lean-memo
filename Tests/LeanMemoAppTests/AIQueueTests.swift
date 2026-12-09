// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemo

@MainActor
@Suite struct AIQueueTests {
    /// Jobs whose work records when it starts and ends, and waits for `gate` before ending.
    @MainActor private final class Log {
        var events: [String] = []
        var open = false

        func work(_ name: String) -> @MainActor () async -> Void {
            { [self] in
                events.append("start \(name)")
                while !open, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                events.append("end \(name)")
            }
        }
    }

    private let first = AIQueue.Job.notes(sessionID: 1)
    private let second = AIQueue.Job.screenshot(id: 10, sessionID: 1)
    private let third = AIQueue.Job.screenshot(id: 11, sessionID: 2)

    @Test func jobsRunOneAtATimeInTheOrderTheyWereAdded() async {
        let queue = AIQueue()
        let log = Log()
        queue.enqueue(first, work: log.work("a"))
        queue.enqueue(second, work: log.work("b"))
        queue.enqueue(third, work: log.work("c"))
        #expect(await eventually { log.events == ["start a"] })
        log.open = true
        #expect(await eventually { log.events == ["start a", "end a", "start b", "end b", "start c", "end c"] })
    }

    @Test func aJobThatIsInTheLineIsNotAddedTwice() async {
        let queue = AIQueue()
        let log = Log()
        queue.enqueue(first, work: log.work("a"))
        queue.enqueue(second, work: log.work("b"))
        queue.enqueue(first, work: log.work("again"))
        queue.enqueue(second, work: log.work("again"))
        #expect(queue.contains(first) && queue.contains(second) && !queue.contains(third))
        log.open = true
        #expect(await eventually { log.events.count == 4 })
        #expect(!log.events.contains("start again"))
    }

    @Test func aFinishedJobCanBeAddedAgain() async {
        let queue = AIQueue()
        let log = Log()
        log.open = true
        queue.enqueue(first, work: log.work("a"))
        #expect(await eventually { !queue.contains(first) })
        queue.enqueue(first, work: log.work("a2"))
        #expect(await eventually { log.events.contains("end a2") })
    }

    @Test func cancellingASessionDropsItsWaitingJobsAndCancelsTheRunningOne() async {
        let queue = AIQueue()
        let log = Log()
        queue.enqueue(first, work: log.work("a"))
        queue.enqueue(second, work: log.work("b"))
        queue.enqueue(third, work: log.work("c"))
        #expect(await eventually { log.events == ["start a"] })
        queue.cancel(sessionID: 1)
        #expect(await eventually { log.events.contains("start c") })
        #expect(!log.events.contains("start b"))
        log.open = true
        #expect(await eventually { log.events.last == "end c" })
        #expect(!queue.contains(second))
    }

    @Test func cancellingEverythingEmptiesTheLine() async {
        let queue = AIQueue()
        let log = Log()
        queue.enqueue(first, work: log.work("a"))
        queue.enqueue(second, work: log.work("b"))
        #expect(await eventually { log.events == ["start a"] })
        queue.cancelAll()
        #expect(await eventually { !queue.contains(first) })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!log.events.contains("start b"))
        #expect(!queue.contains(second))
    }

    @Test func cancellingASessionThatHasNoJobsChangesNothing() async {
        let queue = AIQueue()
        let log = Log()
        queue.enqueue(first, work: log.work("a"))
        queue.cancel(sessionID: 99)
        #expect(queue.contains(first))
        log.open = true
        #expect(await eventually { log.events == ["start a", "end a"] })
    }

    @Test func aJobKnowsItsSession() {
        #expect(first.sessionID == 1 && second.sessionID == 1 && third.sessionID == 2)
    }
}
