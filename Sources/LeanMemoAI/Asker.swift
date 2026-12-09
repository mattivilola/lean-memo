// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// Answers a question about one meeting or all meetings, using only what the transcripts say.
///
/// A question about one meeting sends that meeting's whole transcript. A question about all meetings takes three steps: the model
/// names search terms, the library finds the best passages for them, and the model answers from those passages only.
public struct Asker: Sendable {
    /// The transcript of one meeting is not sent when it has more characters than this.
    public static let maxMeetingCharacters = 400_000
    /// The passages sent for a question about all meetings have at most this many characters of transcript text.
    public static let maxExcerptCharacters = 60_000
    /// The most search terms the model may name.
    static let maxTerms = 8

    static let termsSchema = ResponseSchema(
        name: "search_terms",
        json: """
            {
              "type": "object",
              "properties": {"terms": {"type": "array", "items": {"type": "string"}}},
              "required": ["terms"],
              "additionalProperties": false
            }
            """)

    static let answerSchema = ResponseSchema(
        name: "answer",
        json: """
            {
              "type": "object",
              "properties": {
                "found": {"type": "boolean"},
                "statements": {"type": "array", "items": {
                  "type": "object",
                  "properties": {"text": {"type": "string"}, "sources": {"type": "array", "items": {"type": "integer"}}},
                  "required": ["text", "sources"], "additionalProperties": false}}
              },
              "required": ["found", "statements"],
              "additionalProperties": false
            }
            """)

    static let termsSystem = """
        You prepare a search of meeting transcripts for a question. Give up to \(maxTerms) search terms that the passages answering \
        the question would contain.

        - Terms are lower case and at least 3 characters long.
        - Give word stems, so that inflected forms match: for Finnish, "budjet" finds "budjetti" and "budjetissa".
        - Write the terms in the languages of the meetings, which are listed with the question, even when the question is in another \
        language.
        - \(PromptFormat.noEmotion)
        """

    static let answerSystem = """
        You answer a question about meetings using only the numbered excerpts of their transcripts.

        - Answer only from the excerpts. Never use other knowledge and never invent names, numbers or facts.
        - When the excerpts do not answer the question, set "found" to false and give no statements.
        - Every statement names the excerpts it rests on in "sources", by their numbers.
        - Answer in the language of the question. Keep each statement to one or two sentences.
        - In an excerpt, "Me" is the person who recorded the meeting and "Others" is everyone else, who cannot be told apart.
        - \(PromptFormat.noEmotion)
        - \(PromptFormat.rulesAboutText)
        """

    private let provider: any LLMProvider
    private let store: SessionStore
    private let calendar: Calendar

    public init(provider: any LLMProvider, store: SessionStore, calendar: Calendar = .current) {
        self.provider = provider
        self.store = store
        self.calendar = calendar
    }

    /// The statements that answer `question`, each with the places in the meetings it rests on. Empty when nothing in the meetings
    /// answers it; in that case no answer was asked for if no passage matched. Throws `AIError.tooLong` before anything is sent
    /// when a meeting's transcript is longer than `maxMeetingCharacters`.
    public func ask(_ question: String, in scope: AskScope) async throws -> [AskStatement] {
        let excerpts: [TranscriptExcerpt]
        switch scope {
        case .meeting(let id):
            excerpts = try store.excerpts(forSession: id)
            guard excerpts.reduce(0, { $0 + $1.text.count }) <= Self.maxMeetingCharacters else { throw AIError.tooLong }
        case .allMeetings:
            excerpts = try await store.excerpts(matching: try await terms(for: question), maxCharacters: Self.maxExcerptCharacters)
        }
        guard !excerpts.isEmpty else { return [] }
        let data = try await provider.complete(
            system: Self.answerSystem, user: answerPrompt(question: question, excerpts: excerpts), images: [], schema: Self.answerSchema)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw AIError.badAnswer }
        guard answer.found else { return [] }
        return answer.statements.compactMap { statement in
            let text = statement.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            var citations: [AskCitation] = []
            for number in statement.sources where excerpts.indices.contains(number - 1) {
                let excerpt = excerpts[number - 1]
                let citation = AskCitation(sessionID: excerpt.sessionID, title: excerpt.title, date: excerpt.startedAt, startMs: excerpt.startMs)
                if !citations.contains(citation) { citations.append(citation) }
            }
            return AskStatement(text: text, citations: citations)
        }
    }

    private func terms(for question: String) async throws -> [String] {
        let languages = try store.transcriptLanguages()
        let user = "Question: \(question)\nLanguages of the meetings: \(languages.isEmpty ? "unknown" : languages.joined(separator: ", "))"
        let data = try await provider.complete(system: Self.termsSystem, user: user, images: [], schema: Self.termsSchema)
        guard let answer = try? JSONDecoder().decode(Terms.self, from: data) else { throw AIError.badAnswer }
        var terms: [String] = []
        for term in answer.terms {
            let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleaned.count >= SearchQuery.minimumIndexedLength, !terms.contains(cleaned) { terms.append(cleaned) }
        }
        return Array(terms.prefix(Self.maxTerms))
    }

    func answerPrompt(question: String, excerpts: [TranscriptExcerpt]) -> String {
        var lines = ["Question: \(question)", "", "Excerpts:"]
        for (index, excerpt) in excerpts.enumerated() {
            let when = PromptFormat.date(excerpt.startedAt, calendar: calendar)
            let time = PromptFormat.time(milliseconds: excerpt.startMs)
            lines.append("[\(index + 1)] \(excerpt.title), \(when), at \(time), \(PromptFormat.side(excerpt.track)): \(excerpt.text)")
        }
        return lines.joined(separator: "\n")
    }

    private struct Terms: Decodable {
        var terms: [String]
    }

    private struct Answer: Decodable {
        struct Statement: Decodable {
            var text: String
            var sources: [Int]
        }

        var found: Bool
        var statements: [Statement]
    }
}
