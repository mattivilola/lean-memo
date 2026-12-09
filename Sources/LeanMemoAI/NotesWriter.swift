// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// Writes the notes of one meeting from its transcript.
public struct NotesWriter: Sendable {
    /// A transcript with more characters than this is not sent.
    public static let maxCharacters = 400_000

    static let schema = ResponseSchema(
        name: "meeting_notes",
        json: """
            {
              "type": "object",
              "properties": {
                "summary": {"type": "string"},
                "decisions": {"type": "array", "items": {
                  "type": "object",
                  "properties": {"text": {"type": "string"}, "source": {"type": ["integer", "null"]}},
                  "required": ["text", "source"], "additionalProperties": false}},
                "actionItems": {"type": "array", "items": {
                  "type": "object",
                  "properties": {"text": {"type": "string"}, "owner": {"type": ["string", "null"]}, "source": {"type": ["integer", "null"]}},
                  "required": ["text", "owner", "source"], "additionalProperties": false}},
                "openQuestions": {"type": "array", "items": {
                  "type": "object",
                  "properties": {"text": {"type": "string"}, "source": {"type": ["integer", "null"]}},
                  "required": ["text", "source"], "additionalProperties": false}}
              },
              "required": ["summary", "decisions", "actionItems", "openQuestions"],
              "additionalProperties": false
            }
            """)

    static let system = """
        You write notes for a meeting from its transcript.

        - Use only what the transcript says. Never invent names, numbers, dates or decisions.
        - \(PromptFormat.noEmotion)
        - Write in the language most of the meeting is spoken in.
        - The transcript has two sides: "Me" is the person who recorded the meeting, "Others" is everyone else. The people on the \
        other side cannot be told apart, so do not attribute anything to a named person unless the transcript names that person.
        - "summary" is a few sentences. "decisions" are what the participants decided. "actionItems" are tasks someone is to do; \
        "owner" is that person's name only when the transcript says who, otherwise null. "openQuestions" are questions that were \
        raised and not answered.
        - Empty lists are fine. Keep each point to one sentence.
        - Every point has a "source": the number in square brackets of the transcript paragraph it comes from, or null.
        - \(PromptFormat.rulesAboutText)
        """

    private let provider: any LLMProvider
    private let calendar: Calendar

    public init(provider: any LLMProvider, calendar: Calendar = .current) {
        self.provider = provider
        self.calendar = calendar
    }

    /// The notes for a meeting. A point's source number becomes the time its paragraph starts at; a number that is no paragraph's
    /// becomes no time. Throws `AIError.tooLong` before anything is sent when the transcript is longer than `maxCharacters`.
    public func write(title: String, startedAt: Date, paragraphs: [TranscriptParagraph]) async throws -> NotesContent {
        let user = prompt(title: title, startedAt: startedAt, paragraphs: paragraphs)
        guard user.count <= Self.maxCharacters else { throw AIError.tooLong }
        let data = try await provider.complete(system: Self.system, user: user, images: [], schema: Self.schema)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw AIError.badAnswer }
        func start(_ source: Int?) -> Int? {
            guard let source, paragraphs.indices.contains(source - 1) else { return nil }
            return paragraphs[source - 1].startMs
        }
        return NotesContent(
            summary: answer.summary.trimmingCharacters(in: .whitespacesAndNewlines),
            decisions: answer.decisions.map { NotesContent.Point(text: $0.text, startMs: start($0.source)) },
            actionItems: answer.actionItems.map {
                let owner = $0.owner?.trimmingCharacters(in: .whitespacesAndNewlines)
                return NotesContent.ActionItem(text: $0.text, owner: owner?.isEmpty == false ? owner : nil, startMs: start($0.source))
            },
            openQuestions: answer.openQuestions.map { NotesContent.Point(text: $0.text, startMs: start($0.source)) })
    }

    func prompt(title: String, startedAt: Date, paragraphs: [TranscriptParagraph]) -> String {
        var lines = ["Meeting: \(title)", "Date: \(PromptFormat.date(startedAt, calendar: calendar))", "", "Transcript:"]
        for (index, paragraph) in paragraphs.enumerated() {
            lines.append("[\(index + 1)] \(PromptFormat.time(milliseconds: paragraph.startMs)) \(PromptFormat.side(paragraph.track)): \(paragraph.text)")
        }
        return lines.joined(separator: "\n")
    }

    private struct Answer: Decodable {
        struct Point: Decodable {
            var text: String
            var source: Int?
        }

        struct ActionItem: Decodable {
            var text: String
            var owner: String?
            var source: Int?
        }

        var summary: String
        var decisions: [Point]
        var actionItems: [ActionItem]
        var openQuestions: [Point]
    }
}
