// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore
@testable import LeanMemoUI

@MainActor
@Suite struct ScreenshotsStateTests {
    private let described = LibraryFixtures.describedScreenshots
    private let undescribed = LibraryFixtures.undescribedScreenshots
    private var all: [Screenshot] { described + undescribed }

    @Test func aScreenshotMatchesWhenItsTextAndDescriptionTogetherHaveEveryTerm() {
        // 101: text has "Pricing page" and description has "pricing page"; 102: text and description have pricing and tier.
        #expect(ScreenshotsState.matchingIDs(in: all, terms: ["pricing"]) == [101, 102])
        #expect(ScreenshotsState.matchingIDs(in: all, terms: ["pricing", "cheapest"]) == [102])
        #expect(ScreenshotsState.matchingIDs(in: all, terms: ["northwind", "teams"]) == [103])
        #expect(ScreenshotsState.matchingIDs(in: all, terms: ["zebra"]).isEmpty)
    }

    @Test func caseDiacriticsAndPartsOfWordsDoNotMatter() {
        #expect(ScreenshotsState.matchingIDs(in: all, terms: ["LAUNCH"]).contains(101))
        #expect(ScreenshotsState.matchingIDs(in: all, terms: ["intervie"]) == [104])
    }

    @Test func withNoTermsNothingMatches() {
        #expect(ScreenshotsState.matchingIDs(in: all, terms: []).isEmpty)
    }

    @Test func aScreenshotWithNoTextAndNoDescriptionNeverMatches() {
        #expect(!ScreenshotsState.matchingIDs(in: undescribed, terms: ["a"]).contains(105))
    }

    @Test func theSearchSaysWhichScreenshotsMatchAndHowMany() {
        let state = LibraryFixtures.screenshotsState(all, terms: ["pricing"])
        #expect(state.cards.map(\.isMatch) == [true, true, false, false, false])
        #expect(state.matchCount == 2)
        #expect(LibraryFixtures.screenshotsState(all).matchCount == 0)
    }

    @Test func theCardsKeepTheirActivity() {
        let state = LibraryFixtures.screenshotsState(all, activity: [101: .describing, 104: .failed(.offline)])
        #expect(state.cards.map(\.activity) == [.describing, nil, nil, .failed(.offline), nil])
    }

    @Test func theCardIdIsTheScreenshotId() {
        #expect(LibraryFixtures.screenshotsState(all).cards.map(\.id) == [101, 102, 103, 104, 105])
    }

    @Test func everyKindHasAKeyOfItsOwn() {
        let keys = ScreenshotKind.allCases.map(\.localizationKey)
        #expect(Set(keys).count == keys.count)
        #expect(keys.allSatisfy { $0.hasPrefix("screenshots.kind.") && !$0.contains(" ") })
    }

    @Test func theLibraryKeepsAMeetingThatOnlyItsScreenshotsMatch() {
        let rows = LibraryFixtures.sessions
        let match = ScreenshotMatch(count: 2, firstScreenshotID: 5, firstOffsetMs: 1_000, text: "A chart")
        let query = SearchQuery("revenue")
        let calendar = LibraryFixtures.calendar
        let kept = LibrarySection.make(rows: rows, query: query, screenshotMatches: [5: match], calendar: calendar)
        #expect(kept.flatMap(\.rows).map(\.id) == [5])
        let transcript = TranscriptMatch(count: 1, firstStartMs: 0, firstText: "x")
        let both = LibrarySection.make(rows: rows, query: query, matches: [7: transcript], screenshotMatches: [5: match], calendar: calendar)
        #expect(both.flatMap(\.rows).map(\.id) == [7, 5])
        // Without a query the matches narrow nothing.
        #expect(LibrarySection.make(rows: rows, query: SearchQuery(""), screenshotMatches: [5: match], calendar: calendar).flatMap(\.rows).count == rows.count)
    }
}
