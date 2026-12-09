// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// Everything the notes of one recording are written from.
public struct NotesInput: Sendable, Equatable {
    public var title: String
    public var startedAt: Date
    public var kind: Session.Kind
    /// The name of the place the Mac was in when the recording started.
    public var placeName: String?
    public var eventTitle: String?
    public var eventLocation: String?
    /// The people invited to the calendar event, without the person using the Mac.
    public var attendees: [SessionAttendee]
    public var paragraphs: [TranscriptParagraph]
    /// The screenshots of the recording, in the order they were taken.
    public var screenshots: [Screenshot]

    public init(
        title: String, startedAt: Date, kind: Session.Kind, placeName: String? = nil, eventTitle: String? = nil, eventLocation: String? = nil,
        attendees: [SessionAttendee] = [], paragraphs: [TranscriptParagraph], screenshots: [Screenshot] = []
    ) {
        self.title = title
        self.startedAt = startedAt
        self.kind = kind
        self.placeName = placeName
        self.eventTitle = eventTitle
        self.eventLocation = eventLocation
        self.attendees = attendees
        self.paragraphs = paragraphs
        self.screenshots = screenshots
    }

    public init(session: Session, attendees: [SessionAttendee], paragraphs: [TranscriptParagraph], screenshots: [Screenshot]) {
        self.init(
            title: session.title, startedAt: session.startedAt, kind: session.kind, placeName: session.placeName,
            eventTitle: session.eventTitle, eventLocation: session.eventLocation, attendees: attendees, paragraphs: paragraphs,
            screenshots: screenshots)
    }
}

/// Writes the notes of one recording from its transcript, its calendar event, its place and its screenshots.
public struct NotesWriter: Sendable {
    /// A prompt with more characters than this is not sent.
    public static let maxCharacters = 400_000

    private static let pointSchema = """
        {"type": "object", "properties": {"text": {"type": "string"}, "source": {"type": ["integer", "null"]}}, \
        "required": ["text", "source"], "additionalProperties": false}
        """

    static let schema = ResponseSchema(
        name: "meeting_notes",
        json: """
            {
              "type": "object",
              "properties": {
                "title": {"type": ["string", "null"]},
                "summary": {"type": "string"},
                "participants": {"type": "array", "items": {
                  "type": "object",
                  "properties": {"name": {"type": "string"}, "detail": {"type": ["string", "null"]}},
                  "required": ["name", "detail"], "additionalProperties": false}},
                "topics": {"type": "array", "items": {
                  "type": "object",
                  "properties": {"title": {"type": "string"}, "summary": {"type": "string"}, "source": {"type": ["integer", "null"]}},
                  "required": ["title", "summary", "source"], "additionalProperties": false}},
                "decisions": {"type": "array", "items": \(pointSchema)},
                "actionItems": {"type": "array", "items": {
                  "type": "object",
                  "properties": {
                    "text": {"type": "string"}, "owner": {"type": ["string", "null"]}, "due": {"type": ["string", "null"]},
                    "source": {"type": ["integer", "null"]}},
                  "required": ["text", "owner", "due", "source"], "additionalProperties": false}},
                "openQuestions": {"type": "array", "items": \(pointSchema)},
                "companies": {"type": "array", "items": {"type": "string"}},
                "placeMentioned": {"type": ["string", "null"]}
              },
              "required": [
                "title", "summary", "participants", "topics", "decisions", "actionItems", "openQuestions", "companies", "placeMentioned"
              ],
              "additionalProperties": false
            }
            """)

    static let system = """
        You write notes for a recording of a meeting, or of a person's own spoken note, from its transcript and from the screenshots \
        taken during it.

        - Use only what the transcript and the screenshots say. Never invent names, numbers, dates or decisions.
        - \(PromptFormat.noEmotion)
        - Write in the language most of the recording is spoken in.
        - The transcript has two sides: "Me" is the person who recorded it, "Others" is everyone else. The people on the other side \
        cannot be told apart, so do not attribute anything to a named person unless the transcript names that person.
        - "title" is a short title for the recording, in its language, or null when the content gives none.
        - "summary" is a few sentences. "topics" are what was discussed, in order, each with a short title and a summary of a \
        sentence or two. "decisions" are what the participants decided. "actionItems" are tasks someone is to do; "owner" is that \
        person's name only when the transcript says who, otherwise null, and "due" is the date or deadline as it was said, \
        otherwise null. "openQuestions" are questions that were raised and not answered.
        - "participants" are the people in the meeting; "detail" is a person's company or role when it is known, otherwise null. \
        Start from the people who were invited: a person who is invited is listed even when silent. Add the people whose names are \
        said in the conversation as taking part. Never invent a name. Do not list "Me" or "Others".
        - "companies" are the companies and products that were mentioned. "placeMentioned" is the place of the meeting when the \
        conversation or a screenshot says it, otherwise null.
        - A note, as opposed to a meeting, is one person thinking aloud: write it as their note. Its "participants" are usually empty.
        - The screenshots are numbered [S1], [S2] and so on, with the time they were taken. Use them for exact names, figures and \
        what was shown, and say "shown on screen" where a fact comes only from a screenshot.
        - Empty lists are fine. Keep each point to one sentence.
        - Every topic and point has a "source": the number in square brackets of the transcript paragraph it comes from, or null.
        - \(PromptFormat.rulesAboutText)
        """

    private let provider: any LLMProvider
    private let calendar: Calendar

    public init(provider: any LLMProvider, calendar: Calendar = .current) {
        self.provider = provider
        self.calendar = calendar
    }

    /// The notes for a recording. A source number becomes the time its paragraph starts at; a number that is no paragraph's
    /// becomes no time. Throws `AIError.tooLong` before anything is sent when the transcript and the rest of the prompt are longer
    /// than `maxCharacters`, once the screenshots have been left out.
    public func write(_ input: NotesInput) async throws -> NotesContent {
        let user = try prompt(for: input)
        let data = try await provider.complete(system: Self.system, user: user, images: [], schema: Self.schema)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw AIError.badAnswer }
        let paragraphs = input.paragraphs
        func start(_ source: Int?) -> Int? {
            guard let source, paragraphs.indices.contains(source - 1) else { return nil }
            return paragraphs[source - 1].startMs
        }
        return NotesContent(
            title: Self.cleaned(answer.title), summary: answer.summary.trimmingCharacters(in: .whitespacesAndNewlines),
            participants: answer.participants.compactMap { participant in
                Self.cleaned(participant.name).map { NotesContent.Participant(name: $0, detail: Self.cleaned(participant.detail)) }
            },
            topics: answer.topics.map { NotesContent.Topic(title: $0.title, summary: $0.summary, startMs: start($0.source)) },
            decisions: answer.decisions.map { NotesContent.Point(text: $0.text, startMs: start($0.source)) },
            actionItems: answer.actionItems.map {
                NotesContent.ActionItem(text: $0.text, owner: Self.cleaned($0.owner), due: Self.cleaned($0.due), startMs: start($0.source))
            },
            openQuestions: answer.openQuestions.map { NotesContent.Point(text: $0.text, startMs: start($0.source)) },
            companies: answer.companies.compactMap(Self.cleaned), placeMentioned: Self.cleaned(answer.placeMentioned))
    }

    private static func cleaned(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    // MARK: Prompt

    /// One screenshot in the prompt: the line, and whether it carries a description.
    private struct ScreenshotLine {
        var text: String
        var isDescribed: Bool
    }

    /// The text of the prompt. When it is over `maxCharacters` the screenshots are cut down: first the recognised text of the ones
    /// that have no description, then the descriptions from the oldest. Throws `AIError.tooLong` when the rest alone is too long.
    func prompt(for input: NotesInput) throws -> String {
        let head = header(of: input) + ["", "Transcript:"] + input.paragraphs.enumerated().map { index, paragraph in
            "[\(index + 1)] \(PromptFormat.time(milliseconds: paragraph.startMs)) \(PromptFormat.side(paragraph.track)): \(paragraph.text)"
        }
        let base = head.joined(separator: "\n")
        let heading = "\n\nScreenshots:"
        guard base.count <= Self.maxCharacters else { throw AIError.tooLong }
        var lines = screenshotLines(of: input)
        var counts = lines.map { $0.text.count + 1 }
        var length = base.count + (lines.isEmpty ? 0 : heading.count) + counts.reduce(0, +)
        if length > Self.maxCharacters {
            for index in lines.indices.reversed() where !lines[index].isDescribed {
                length -= counts[index]
                lines.remove(at: index)
                counts.remove(at: index)
            }
            if lines.isEmpty { length -= heading.count }
        }
        var dropped = 0
        while length > Self.maxCharacters, dropped < lines.count {
            length -= counts[dropped]
            dropped += 1
        }
        let kept = lines[dropped...]
        return kept.isEmpty ? base : base + heading + "\n" + kept.map(\.text).joined(separator: "\n")
    }

    private func header(of input: NotesInput) -> [String] {
        var lines = [
            "\(input.kind == .note ? "Note" : "Meeting"): \(input.title)", "Date: \(PromptFormat.date(input.startedAt, calendar: calendar))",
        ]
        if let place = input.placeName { lines.append("Place of the Mac: \(place)") }
        if let title = input.eventTitle { lines.append("Calendar event: \(title)") }
        if let location = input.eventLocation { lines.append("Calendar event location: \(location)") }
        if !input.attendees.isEmpty {
            lines.append("Invited:")
            for attendee in input.attendees {
                let email = attendee.email.map { " <\($0)>" } ?? ""
                lines.append("- \(attendee.name)\(email)\(attendee.isOrganizer ? " (organiser)" : "")")
            }
        }
        return lines
    }

    private func screenshotLines(of input: NotesInput) -> [ScreenshotLine] {
        var lines: [ScreenshotLine] = []
        for (index, screenshot) in input.screenshots.enumerated() {
            let offset = screenshot.offsetMs ?? max(Int(screenshot.takenAt.timeIntervalSince(input.startedAt) * 1000), 0)
            let prefix = "[S\(index + 1)] \(PromptFormat.time(milliseconds: offset))"
            let text = screenshot.textForAI.split(whereSeparator: \.isNewline).joined(separator: " ")
            guard !text.isEmpty else { continue }
            if let description = screenshot.description {
                let what = [description.kind.rawValue, description.title].compactMap { $0 }.joined(separator: ", ")
                lines.append(ScreenshotLine(text: "\(prefix) \(what): \(text)", isDescribed: true))
            } else {
                lines.append(ScreenshotLine(text: "\(prefix) text on screen: \(text)", isDescribed: false))
            }
        }
        return lines
    }

    private struct Answer: Decodable {
        struct Participant: Decodable {
            var name: String
            var detail: String?
        }

        struct Topic: Decodable {
            var title: String
            var summary: String
            var source: Int?
        }

        struct Point: Decodable {
            var text: String
            var source: Int?
        }

        struct ActionItem: Decodable {
            var text: String
            var owner: String?
            var due: String?
            var source: Int?
        }

        var title: String?
        var summary: String
        var participants: [Participant]
        var topics: [Topic]
        var decisions: [Point]
        var actionItems: [ActionItem]
        var openQuestions: [Point]
        var companies: [String]
        var placeMentioned: String?
    }
}
