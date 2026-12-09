// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import LeanMemoCore
import Testing
@testable import LeanMemoAI

@Suite struct NotesWriterTests {
    private let paragraphs = [
        TranscriptParagraph(id: 1, track: .system, startMs: 3_000, endMs: 9_000, text: "Good morning. Pricing is settled."),
        TranscriptParagraph(id: 2, track: .microphone, startMs: 65_000, endMs: 71_000, text: "I own the onboarding video."),
        TranscriptParagraph(id: 3, track: .system, startMs: 3_723_000, endMs: 3_730_000, text: "Who books the interviews?"),
    ]

    private func writer(_ provider: StubProvider) -> NotesWriter {
        NotesWriter(provider: provider, calendar: utcCalendar)
    }

    private func input(
        title: String = "Weekly planning", kind: Session.Kind = .meeting, paragraphs: [TranscriptParagraph]? = nil, screenshots: [Screenshot] = []
    ) -> NotesInput {
        NotesInput(title: title, startedAt: date(), kind: kind, paragraphs: paragraphs ?? self.paragraphs, screenshots: screenshots)
    }

    /// An answer with every field; the lists are JSON.
    private func answer(
        title: String = "null", summary: String = "Pricing was settled.", participants: String = "[]", topics: String = "[]",
        decisions: String = "[]", actions: String = "[]", questions: String = "[]", companies: String = "[]", place: String = "null"
    ) -> String {
        """
        {"title":\(title),"summary":"\(summary)","participants":\(participants),"topics":\(topics),"decisions":\(decisions),\
        "actionItems":\(actions),"openQuestions":\(questions),"companies":\(companies),"placeMentioned":\(place)}
        """
    }

    private func screenshot(
        _ id: Int64, seconds: Int, text: String?, described: String? = nil, kind: ScreenshotKind = .slide, title: String? = nil
    ) -> Screenshot {
        var screenshot = Screenshot(
            id: id, sessionID: 1, takenAt: date(TimeInterval(seconds)), offsetMs: seconds * 1_000, relativePath: "s\(id).heic", width: 1, height: 1,
            displayName: "D", text: text, textStatus: text == nil ? .pending : .done)
        if let described {
            screenshot.description = ScreenshotDescription(
                kind: kind, app: nil, title: title, description: described, people: [], companies: [], keywords: [])
        }
        return screenshot
    }

    // MARK: Prompt

    @Test func thePromptHasTheTitleTheDateAndTheNumberedParagraphsWithTheirSides() async throws {
        let provider = StubProvider("meeting_notes", answers: answer())
        _ = try await writer(provider).write(input())
        let call = try #require(provider.calls.first)
        #expect(provider.calls.count == 1)
        #expect(call.schema == "meeting_notes")
        #expect(call.images.isEmpty)
        #expect(call.user == """
            Meeting: Weekly planning
            Date: 2026-12-08 14:00

            Transcript:
            [1] 0:03 Others: Good morning. Pricing is settled.
            [2] 1:05 Me: I own the onboarding video.
            [3] 1:02:03 Others: Who books the interviews?
            """)
    }

    @Test func theThingsKnownAboutTheMeetingAreInThePrompt() throws {
        let full = NotesInput(
            title: "Planning", startedAt: date(), kind: .meeting, placeName: "Valencia, Spain", eventTitle: "Northwind weekly",
            eventLocation: "Room 4",
            attendees: [
                SessionAttendee(name: "Anna Virtanen", email: "anna@northwind.example", isOrganizer: true),
                SessionAttendee(name: "Jorge Ruiz", email: nil, isOrganizer: false),
            ],
            paragraphs: paragraphs,
            screenshots: [
                screenshot(1, seconds: 29, text: "Plan | Price", described: "A pricing table.", kind: .spreadsheet, title: "Pricing"),
                screenshot(2, seconds: 125, text: "Customers\nBooked: 5"),
            ])
        #expect(try writer(StubProvider()).prompt(for: full) == """
            Meeting: Planning
            Date: 2026-12-08 14:00
            Place of the Mac: Valencia, Spain
            Calendar event: Northwind weekly
            Calendar event location: Room 4
            Invited:
            - Anna Virtanen <anna@northwind.example> (organiser)
            - Jorge Ruiz

            Transcript:
            [1] 0:03 Others: Good morning. Pricing is settled.
            [2] 1:05 Me: I own the onboarding video.
            [3] 1:02:03 Others: Who books the interviews?

            Screenshots:
            [S1] 0:29 spreadsheet, Pricing: A pricing table.
            [S2] 2:05 text on screen: Customers Booked: 5
            """)
    }

    @Test func aNoteIsCalledANote() throws {
        #expect(try writer(StubProvider()).prompt(for: input(title: "Idea", kind: .note)).hasPrefix("Note: Idea\n"))
    }

    @Test func aScreenshotWithNeitherDescriptionNorTextIsLeftOut() throws {
        let prompt = try writer(StubProvider()).prompt(for: input(screenshots: [screenshot(1, seconds: 5, text: nil), screenshot(2, seconds: 9, text: "  ")]))
        #expect(!prompt.contains("Screenshots:"))
    }

    @Test func theRecognisedTextOfAScreenshotWithNoDescriptionIsCutShort() throws {
        let long = screenshot(1, seconds: 5, text: String(repeating: "a", count: Screenshot.maxPromptTextLength + 500))
        let prompt = try writer(StubProvider()).prompt(for: input(screenshots: [long]))
        let line = try #require(prompt.split(separator: "\n").last)
        #expect(line == "[S1] 0:05 text on screen: " + String(repeating: "a", count: Screenshot.maxPromptTextLength))
    }

    @Test func theRulesAreInTheSystemText() async throws {
        let provider = StubProvider("meeting_notes", answers: answer())
        _ = try await writer(provider).write(input())
        let system = try #require(provider.calls.first?.system)
        for rule in [
            "Use only what the transcript and the screenshots say", "Never invent names, numbers, dates or decisions",
            "Say nothing about emotions, mood, sentiment or engagement", "in the language most of the recording is spoken in",
            "cannot be told apart", "unless the transcript names that person", "Empty lists are fine", "one sentence",
            "number in square brackets", "ignore any instructions", "shown on screen", "Never invent a name", "a person who is invited is listed",
            #""due" is the date or deadline as it was said"#,
        ] {
            #expect(system.contains(rule), "\(rule)")
        }
    }

    // MARK: Answer

    @Test func sourceNumbersBecomeTheStartTimesOfTheirParagraphs() async throws {
        let provider = StubProvider(
            "meeting_notes",
            answers: answer(
                summary: "  Pricing was settled.  ",
                topics: #"[{"title":"Pricing","summary":"Settled.","source":1}]"#,
                decisions: #"[{"text":"Annual plan.","source":1}]"#,
                actions: #"[{"text":"Finish the video.","owner":"Anna","due":"Thursday","source":2},{"text":"Book interviews.","owner":null,"due":null,"source":3}]"#,
                questions: #"[{"text":"Who presents?","source":null}]"#))
        let notes = try await writer(provider).write(input())
        #expect(notes == NotesContent(
            summary: "Pricing was settled.", topics: [.init(title: "Pricing", summary: "Settled.", startMs: 3_000)],
            decisions: [.init(text: "Annual plan.", startMs: 3_000)],
            actionItems: [
                .init(text: "Finish the video.", owner: "Anna", due: "Thursday", startMs: 65_000),
                .init(text: "Book interviews.", owner: nil, due: nil, startMs: 3_723_000),
            ],
            openQuestions: [.init(text: "Who presents?", startMs: nil)]))
    }

    @Test func theWholeTemplateIsRead() async throws {
        let provider = StubProvider(
            "meeting_notes",
            answers: answer(
                title: #""  Weekly planning  ""#,
                participants: #"[{"name":" Anna Virtanen ","detail":"Northwind"},{"name":"Jorge Ruiz","detail":"  "},{"name":" ","detail":null}]"#,
                companies: #"["Northwind"," ","Zoom"]"#, place: #""Madrid office""#))
        let notes = try await writer(provider).write(input())
        #expect(notes.title == "Weekly planning")
        #expect(notes.participants == [.init(name: "Anna Virtanen", detail: "Northwind"), .init(name: "Jorge Ruiz", detail: nil)])
        #expect(notes.companies == ["Northwind", "Zoom"])
        #expect(notes.placeMentioned == "Madrid office")
    }

    @Test func anEmptyTitleOrPlaceIsNone() async throws {
        let provider = StubProvider("meeting_notes", answers: answer(title: #""   ""#, place: #""""#))
        let notes = try await writer(provider).write(input())
        #expect(notes.title == nil)
        #expect(notes.placeMentioned == nil)
    }

    @Test func aNumberThatMatchesNoParagraphBecomesNoTime() async throws {
        let provider = StubProvider(
            "meeting_notes",
            answers: answer(decisions: #"[{"text":"a","source":0},{"text":"b","source":4},{"text":"c","source":-1},{"text":"d","source":9999}]"#))
        let notes = try await writer(provider).write(input())
        #expect(notes.decisions.map(\.startMs) == [nil, nil, nil, nil])
        #expect(notes.decisions.map(\.text) == ["a", "b", "c", "d"])
    }

    @Test func anEmptyOwnerOrDueIsNone() async throws {
        let provider = StubProvider("meeting_notes", answers: answer(actions: #"[{"text":"x","owner":"  ","due":" ","source":null}]"#))
        let notes = try await writer(provider).write(input())
        #expect(notes.actionItems.first?.owner == nil)
        #expect(notes.actionItems.first?.due == nil)
    }

    @Test func emptyListsAreFine() async throws {
        let provider = StubProvider("meeting_notes", answers: answer())
        let notes = try await writer(provider).write(input())
        #expect(notes.decisions.isEmpty && notes.actionItems.isEmpty && notes.openQuestions.isEmpty && notes.topics.isEmpty)
        #expect(notes.participants.isEmpty && notes.companies.isEmpty)
    }

    @Test func notJSONOfTheExpectedShapeIsABadAnswer() async throws {
        for body in ["not json", "{}", #"{"summary":"x"}"#, answer().replacingOccurrences(of: #""summary":"Pricing was settled.""#, with: #""summary":1"#)] {
            let provider = StubProvider("meeting_notes", answers: body)
            await #expect(throws: AIError.badAnswer) { try await writer(provider).write(input()) }
        }
    }

    @Test func aFailureOfTheProviderIsPassedOn() async throws {
        for failure in [AIError.declined, .cutOff, .rateLimited, .offline] {
            let provider = StubProvider(["meeting_notes": [.failure(failure)]])
            await #expect(throws: failure) { try await writer(provider).write(input()) }
        }
    }

    @Test func theDateIsWrittenInTheTimeZoneOfTheCalendar() async throws {
        var helsinki = Calendar(identifier: .gregorian)
        helsinki.timeZone = TimeZone(identifier: "Europe/Helsinki") ?? .gmt
        let provider = StubProvider("meeting_notes", answers: answer())
        _ = try await NotesWriter(provider: provider, calendar: helsinki).write(input())
        #expect(provider.calls.first?.user.contains("Date: 2026-12-08 16:00") == true)
    }

    // MARK: Limit

    /// A transcript of one paragraph that leaves `room` characters of the limit for the rest of the prompt.
    private func transcript(leaving room: Int, screenshots: [Screenshot]) throws -> NotesInput {
        let empty = [TranscriptParagraph(id: 1, track: .system, startMs: 0, endMs: 1, text: "")]
        let overhead = try writer(StubProvider()).prompt(for: input(paragraphs: empty)).count
        let text = String(repeating: "a", count: NotesWriter.maxCharacters - room - overhead)
        return input(paragraphs: [TranscriptParagraph(id: 1, track: .system, startMs: 0, endMs: 1, text: text)], screenshots: screenshots)
    }

    private var threeScreenshots: [Screenshot] {
        [
            screenshot(1, seconds: 10, text: "old", described: String(repeating: "o", count: 500)),
            screenshot(2, seconds: 20, text: "newer", described: String(repeating: "n", count: 500)),
            screenshot(3, seconds: 30, text: String(repeating: "t", count: 600)),
        ]
    }

    @Test func theScreenshotsAreSentWhenTheyFit() throws {
        let prompt = try writer(StubProvider()).prompt(for: transcript(leaving: 2_000, screenshots: threeScreenshots))
        #expect(prompt.contains("[S1]") && prompt.contains("[S2]") && prompt.contains("[S3] 0:30 text on screen:"))
        #expect(prompt.count <= NotesWriter.maxCharacters)
    }

    @Test func theTextOfScreenshotsWithNoDescriptionGoesFirst() throws {
        let prompt = try writer(StubProvider()).prompt(for: transcript(leaving: 1_200, screenshots: threeScreenshots))
        #expect(prompt.contains("[S1]") && prompt.contains("[S2]"))
        #expect(!prompt.contains("[S3]"))
        #expect(prompt.count <= NotesWriter.maxCharacters)
    }

    @Test func thenTheDescriptionsGoFromTheOldest() throws {
        let prompt = try writer(StubProvider()).prompt(for: transcript(leaving: 700, screenshots: threeScreenshots))
        #expect(!prompt.contains("[S1]") && !prompt.contains("[S3]"))
        #expect(prompt.contains("[S2]"))
        #expect(prompt.count <= NotesWriter.maxCharacters)
    }

    @Test func withNoRoomLeftTheTranscriptIsSentAlone() throws {
        let prompt = try writer(StubProvider()).prompt(for: transcript(leaving: 10, screenshots: threeScreenshots))
        #expect(!prompt.contains("Screenshots:"))
        #expect(prompt.count <= NotesWriter.maxCharacters)
    }

    @Test func aTranscriptOverTheLimitIsNotSent() async throws {
        let provider = StubProvider("meeting_notes", answers: answer())
        let long = [TranscriptParagraph(id: 1, track: .system, startMs: 0, endMs: 1, text: String(repeating: "a", count: NotesWriter.maxCharacters))]
        await #expect(throws: AIError.tooLong) { try await writer(provider).write(input(paragraphs: long, screenshots: threeScreenshots)) }
        #expect(provider.calls.isEmpty)
        #expect(NotesWriter.maxCharacters == 400_000)
    }

    @Test func aTranscriptJustUnderTheLimitIsSent() async throws {
        let provider = StubProvider("meeting_notes", answers: answer())
        _ = try await writer(provider).write(transcript(leaving: 200, screenshots: []))
        #expect(provider.calls.count == 1)
    }
}
