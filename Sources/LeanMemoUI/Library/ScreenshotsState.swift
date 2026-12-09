// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// What the app is doing to describe one screenshot. It lives in memory only; a screenshot with neither has nothing going on.
public enum DescriptionActivity: Equatable, Sendable {
    case describing
    case failed(AIError)
}

/// One screenshot as the Screenshots tab shows it.
public struct ScreenshotCard: Equatable, Sendable, Identifiable {
    public var screenshot: Screenshot
    /// Where the picture's file is.
    public var url: URL
    public var activity: DescriptionActivity?
    /// Whether the search that is active finds the screenshot.
    public var isMatch: Bool

    public init(screenshot: Screenshot, url: URL, activity: DescriptionActivity? = nil, isMatch: Bool = false) {
        self.screenshot = screenshot
        self.url = url
        self.activity = activity
        self.isMatch = isMatch
    }

    public var id: Int64 { screenshot.id ?? 0 }
}

/// What the Screenshots tab shows: the screenshots of the selected recording, in the order they were taken.
public struct ScreenshotsState: Equatable, Sendable {
    public var cards: [ScreenshotCard]
    /// Whether the AI can be asked to describe a picture now: one is connected, and the meeting is not kept from it.
    public var canDescribe: Bool

    public init(cards: [ScreenshotCard] = [], canDescribe: Bool = false) {
        self.cards = cards
        self.canDescribe = canDescribe
    }

    /// How many screenshots the search that is active finds.
    public var matchCount: Int { cards.reduce(0) { $0 + ($1.isMatch ? 1 : 0) } }

    /// The ids of the screenshots that contain every term in their recognised text and description together, as the search finds them.
    public static func matchingIDs(in screenshots: [Screenshot], terms: [String]) -> Set<Int64> {
        guard !terms.isEmpty else { return [] }
        return Set(
            screenshots.compactMap { screenshot in
                let text = [screenshot.text, screenshot.descriptionText].compactMap { $0 }.joined(separator: "\n")
                return TextMatches.contains(text, allOf: terms) ? screenshot.id : nil
            })
    }
}

extension ScreenshotKind {
    /// The key of the kind's name in the strings. Not the raw value, which is what the AI is told and has spaces in it.
    var localizationKey: String {
        switch self {
        case .slide: "screenshots.kind.slide"
        case .document: "screenshots.kind.document"
        case .spreadsheet: "screenshots.kind.spreadsheet"
        case .chat: "screenshots.kind.chat"
        case .email: "screenshots.kind.email"
        case .webPage: "screenshots.kind.webPage"
        case .code: "screenshots.kind.code"
        case .design: "screenshots.kind.design"
        case .videoCall: "screenshots.kind.videoCall"
        case .dashboard: "screenshots.kind.dashboard"
        case .other: "screenshots.kind.other"
        }
    }
}

/// A request to show a screenshot in the open Screenshots tab, such as the one a citation points to.
public struct ScreenshotReveal: Equatable, Sendable {
    public var screenshotID: Int64
    /// Changes with every request, so asking for the same screenshot again is a new request.
    public var number: Int

    public init(screenshotID: Int64, number: Int) {
        self.screenshotID = screenshotID
        self.number = number
    }
}
