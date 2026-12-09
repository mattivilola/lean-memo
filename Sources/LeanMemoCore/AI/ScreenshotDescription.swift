// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// What a picture of a screen mostly shows, as the AI names it.
public enum ScreenshotKind: String, Codable, CaseIterable, Sendable {
    case slide, document, spreadsheet, chat, email
    case webPage = "web page"
    case code, design
    case videoCall = "video call"
    case dashboard, other
}

/// What the AI wrote about one screenshot, so that it can be found by search and used to answer questions.
public struct ScreenshotDescription: Codable, Equatable, Sendable {
    public var kind: ScreenshotKind
    /// The app or site shown, when it can be told.
    public var app: String?
    /// The title of the window, document, slide or page.
    public var title: String?
    /// What is shown, in enough detail for someone who cannot see the picture.
    public var description: String
    public var people: [String]
    public var companies: [String]
    public var keywords: [String]

    public init(
        kind: ScreenshotKind, app: String? = nil, title: String? = nil, description: String, people: [String] = [],
        companies: [String] = [], keywords: [String] = []
    ) {
        self.kind = kind
        self.app = app
        self.title = title
        self.description = description
        self.people = people
        self.companies = companies
        self.keywords = keywords
    }

    /// The description as one plain text, which is what search looks in: title, app, description, people, companies and keywords.
    public var searchText: String {
        ([title, app, description] + [people, companies, keywords].map { $0.joined(separator: ", ") })
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
