// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct ScreenshotPlanTests {
    private let session = ScreenshotPlan.ActiveSession(
        id: 5, folderPath: "Sessions/2026-12/2026-12-08 14.00 Zoom", startedAt: date())

    @Test func insideARecordingTheFileGoesIntoTheSessionFolder() {
        let plan = ScreenshotPlan.make(now: date(754.5), session: session, existingNames: [], calendar: utcCalendar)
        #expect(plan.sessionID == 5)
        #expect(plan.relativePath == "Sessions/2026-12/2026-12-08 14.00 Zoom/screenshot-141234.heic")
        #expect(plan.offsetMs == 754_500)
    }

    @Test func outsideARecordingTheFileGoesIntoTheMonthFolder() {
        let plan = ScreenshotPlan.make(now: date(754), session: nil, existingNames: [], calendar: utcCalendar)
        #expect(plan.sessionID == nil)
        #expect(plan.relativePath == "Screenshots/2026-12/2026-12-08 141234.heic")
        #expect(plan.offsetMs == nil)
    }

    @Test func aTakenNameGetsACounter() {
        let taken: Set = ["screenshot-140000.heic", "screenshot-140000-2.heic", "other.heic"]
        let inside = ScreenshotPlan.make(now: date(), session: session, existingNames: taken, calendar: utcCalendar)
        #expect(inside.relativePath.hasSuffix("/screenshot-140000-3.heic"))
        let outside = ScreenshotPlan.make(
            now: date(), session: nil, existingNames: ["2026-12-08 140000.heic"], calendar: utcCalendar)
        #expect(outside.relativePath == "Screenshots/2026-12/2026-12-08 140000-2.heic")
    }

    @Test func theDirectoryMatchesTheFile() {
        for active in [session, nil] {
            let directory = ScreenshotPlan.directory(now: date(), session: active, calendar: utcCalendar)
            let plan = ScreenshotPlan.make(now: date(), session: active, existingNames: [], calendar: utcCalendar)
            #expect(plan.relativePath.hasPrefix(directory + "/"))
        }
    }

    @Test func theOffsetNeverGoesBelowZero() {
        let plan = ScreenshotPlan.make(now: date(-5), session: session, existingNames: [], calendar: utcCalendar)
        #expect(plan.offsetMs == 0)
    }

    @Test func nameFollowsTheCalendarTimeZone() {
        var helsinki = Calendar(identifier: .gregorian)
        helsinki.timeZone = TimeZone(identifier: "Europe/Helsinki") ?? .gmt
        let plan = ScreenshotPlan.make(now: date(), session: nil, existingNames: [], calendar: helsinki)
        #expect(plan.relativePath == "Screenshots/2026-12/2026-12-08 160000.heic")
    }
}
