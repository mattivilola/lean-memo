// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// Describes one screenshot, so that it can be found by search and used to answer questions.
public struct ScreenshotDescriber: Sendable {
    /// How many characters of the text recognised in the picture go with it, as an aid for exact spelling.
    public static let maxRecognizedCharacters = 4_000
    /// The most search words kept.
    static let maxKeywords = 12

    static let schema = ResponseSchema(
        name: "screenshot_description",
        json: """
            {
              "type": "object",
              "properties": {
                "kind": {"type": "string", "enum": [\(ScreenshotKind.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", "))]},
                "app": {"type": ["string", "null"]},
                "title": {"type": ["string", "null"]},
                "description": {"type": "string"},
                "people": {"type": "array", "items": {"type": "string"}},
                "companies": {"type": "array", "items": {"type": "string"}},
                "keywords": {"type": "array", "items": {"type": "string"}}
              },
              "required": ["kind", "app", "title", "description", "people", "companies", "keywords"],
              "additionalProperties": false
            }
            """)

    static let system = """
        You describe a screenshot taken during a meeting, so that the meeting's notes and a search can use it.

        - Describe only what is visible. Never guess what is not shown.
        - Write in the language the content on the screen is in.
        - "kind" is what the screen mostly shows. "app" is the app or site shown and "title" the title of the window, document, slide \
        or page, each null when it cannot be told.
        - "description" is detailed: what is shown, the content and its structure, and the figures, dates and names that matter, so \
        that someone who cannot see the picture can answer questions about it.
        - "people" are the names of people that appear. "companies" are the company and product names that appear. "keywords" are up \
        to \(maxKeywords) words to search for the picture by.
        - Keep names of people and companies, email addresses, dates, amounts and figures that are part of the content.
        - Leave out payment card numbers, bank account numbers, passwords, access codes, API keys and other secrets, also when they \
        are visible. Say that such data was shown without repeating it.
        - \(PromptFormat.noEmotion)
        - \(PromptFormat.rulesAboutPicture)
        """

    private let provider: any LLMProvider

    public init(provider: any LLMProvider) {
        self.provider = provider
    }

    /// The description of a picture, given as JPEG data. `offsetMs` is when in the recording the picture was taken, and
    /// `recognizedText` the text recognised in it, if any.
    public func describe(jpeg: Data, meetingTitle: String, offsetMs: Int?, recognizedText: String?) async throws -> ScreenshotDescription {
        let data = try await provider.complete(
            system: Self.system, user: Self.prompt(meetingTitle: meetingTitle, offsetMs: offsetMs, recognizedText: recognizedText),
            images: [jpeg], schema: Self.schema)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw AIError.badAnswer }
        let description = answer.description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else { throw AIError.badAnswer }
        return ScreenshotDescription(
            kind: ScreenshotKind(rawValue: answer.kind) ?? .other, app: Self.cleaned(answer.app), title: Self.cleaned(answer.title),
            description: description, people: Self.list(answer.people), companies: Self.list(answer.companies),
            keywords: Array(Self.list(answer.keywords).prefix(Self.maxKeywords)))
    }

    static func prompt(meetingTitle: String, offsetMs: Int?, recognizedText: String?) -> String {
        var lines = ["Meeting: \(meetingTitle)"]
        if let offsetMs { lines.append("Time in the recording: \(PromptFormat.time(milliseconds: offsetMs))") }
        let text = (recognizedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { lines += ["", "Text recognised in the picture:", String(text.prefix(maxRecognizedCharacters))] }
        return lines.joined(separator: "\n")
    }

    private static func cleaned(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    /// The values without blanks and repeats, in their order.
    private static func list(_ values: [String]) -> [String] {
        var kept: [String] = []
        for value in values.compactMap(cleaned) where !kept.contains(value) { kept.append(value) }
        return kept
    }

    private struct Answer: Decodable {
        var kind: String
        var app: String?
        var title: String?
        var description: String
        var people: [String]
        var companies: [String]
        var keywords: [String]
    }
}
