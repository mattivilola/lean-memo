// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import Foundation
import Testing
@testable import LeanMemoCapture

@Suite struct RebuildRetryPolicyTests {
    @Test func allowsNineRetriesAfterTheFirstFailureThenGivesUp() {
        var policy = RebuildRetryPolicy()
        for _ in 0..<9 {
            let retry = policy.recordFailure()
            #expect(retry)
        }
        let retry = policy.recordFailure()
        #expect(!retry)
        #expect(policy.delay == .seconds(1))
    }

    @Test func successResetsTheCount() {
        var policy = RebuildRetryPolicy(maximumAttempts: 3)
        let results = [policy.recordFailure(), policy.recordFailure()]
        policy.reset()
        let afterReset = [policy.recordFailure(), policy.recordFailure(), policy.recordFailure()]
        #expect(results == [true, true])
        #expect(afterReset == [true, true, false])
    }

    @Test func writerRunsEveryFinishCompletion() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("leanmemo-finish-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingWriter(url: url, ring: FrameRing(minimumCapacity: 1024), inputRate: 48_000) { _ in }
        async let first: Void = writer.finish()
        async let second: Void = writer.finish()
        _ = await (first, second)
        await writer.finish()
        #expect(writer.currentFailure == nil)
    }
}
