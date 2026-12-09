// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct SessionExportTests {
    private let english = Locale(identifier: "en_GB")
    private let labels = SessionExport.Labels(
        me: "Me", others: "Others", transcript: "Transcript", summary: "Summary", whoAndWhere: "Who and where", participants: "Participants",
        place: "Place", companies: "Companies", topics: "Topics", decisions: "Decisions", actionItems: "Action items",
        openQuestions: "Open questions", ownerFormat: "Owner: %@", dueFormat: "Due: %@")

    private func session(title: String = "Weekly planning", appName: String? = "Zoom", endedAfter: TimeInterval? = 2_700) -> Session {
        Session(
            id: 1, kind: .meeting, appID: "zoom", appName: appName, title: title, startedAt: date(), endedAt: endedAfter.map { date($0) },
            status: .done, folderPath: "Sessions/x", audioFile: "audio.m4a", consentLineCopied: false)
    }

    private func segment(_ id: Int64, _ track: Segment.Track, _ startMs: Int, _ endMs: Int, _ text: String) -> Segment {
        Segment(id: id, sessionID: 1, track: track, startMs: startMs, endMs: endMs, text: text, language: "en")
    }

    @Test func mergesSegmentsOfOneSideCloseTogether() {
        let paragraphs = TranscriptParagraph.merging([
            segment(1, .microphone, 0, 4_000, "Good morning."),
            segment(2, .microphone, 5_500, 8_000, "Shall we start?"),
            segment(3, .system, 9_000, 12_000, "Yes, please."),
            segment(4, .microphone, 12_500, 14_000, "Great."),
            segment(5, .microphone, 17_000, 18_000, "Next item."),
        ])
        #expect(paragraphs.map(\.text) == ["Good morning. Shall we start?", "Yes, please.", "Great.", "Next item."])
        #expect(paragraphs.map(\.id) == [1, 3, 4, 5])
        #expect(paragraphs[0].startMs == 0)
        #expect(paragraphs[0].endMs == 8_000)
    }

    @Test func mergeBoundaryIsInclusiveAtTwoSeconds() {
        let merged = TranscriptParagraph.merging([segment(1, .system, 0, 1_000, "a"), segment(2, .system, 3_000, 4_000, "b")])
        let split = TranscriptParagraph.merging([segment(1, .system, 0, 1_000, "a"), segment(2, .system, 3_001, 4_000, "b")])
        #expect(merged.count == 1)
        #expect(split.count == 2)
    }

    @Test func overlappingSegmentsOfOneSideKeepTheLongerEnd() {
        let paragraphs = TranscriptParagraph.merging([segment(1, .microphone, 0, 5_000, "a"), segment(2, .microphone, 3_000, 4_000, "b")])
        #expect(paragraphs.count == 1)
        #expect(paragraphs[0].endMs == 5_000)
    }

    @Test func emptySegmentsAreSkippedAndTextIsTrimmed() {
        let paragraphs = TranscriptParagraph.merging([
            segment(1, .microphone, 0, 1_000, "  Hello \n"), segment(2, .microphone, 1_000, 2_000, "   "), segment(3, .microphone, 2_000, 3_000, "there"),
        ])
        #expect(paragraphs.map(\.text) == ["Hello there"])
    }

    @Test func documentHasHeadingDetailsAndLabelledParagraphs() {
        let text = SessionExport.document(
            session: session(),
            segments: [
                segment(1, .microphone, 42_000, 45_000, "Hello."), segment(2, .microphone, 46_000, 48_000, "How are you?"),
                segment(3, .system, 65_000, 70_000, "Fine, thanks."),
            ],
            labels: labels, locale: english, timeZone: .gmt).markdown
        #expect(text == """
            # Weekly planning

            Tuesday, 8 December 2026 · 14:00–14:45 · 45 min · Zoom

            **Me** 0:42

            Hello. How are you?

            **Others** 1:05

            Fine, thanks.

            """)
    }

    private let fullNotes = NotesContent(
        summary: "Pricing is settled.",
        participants: [.init(name: "Anna Virtanen", detail: "Northwind"), .init(name: "Me", detail: nil)],
        topics: [.init(title: "Pricing", summary: "The annual plan is chosen.", startMs: 27_000)],
        decisions: [.init(text: "Launch with the annual plan.", startMs: 27_000)],
        actionItems: [
            .init(text: "Send the figures.", owner: "Anna", due: "today", startMs: 27_000), .init(text: "Book interviews.", owner: nil, due: nil, startMs: nil),
        ],
        openQuestions: [.init(text: "Who presents?", startMs: 122_000)], companies: ["Northwind", "Zoom"], placeMentioned: "Madrid office")

    @Test func theNotesComeAboveTheTranscript() {
        let text = SessionExport.document(
            session: session(), segments: [segment(1, .microphone, 42_000, 45_000, "Hello.")], notes: fullNotes, labels: labels, locale: english,
            timeZone: .gmt).markdown
        #expect(text == """
            # Weekly planning

            Tuesday, 8 December 2026 · 14:00–14:45 · 45 min · Zoom

            ## Summary

            Pricing is settled.

            ## Who and where

            **Participants**

            - Anna Virtanen (Northwind)
            - Me

            **Place:** Madrid office

            **Companies:** Northwind, Zoom

            ## Topics

            - **Pricing** (0:27): The annual plan is chosen.

            ## Decisions

            - Launch with the annual plan. (0:27)

            ## Action items

            - Send the figures. — Owner: Anna · Due: today (0:27)
            - Book interviews.

            ## Open questions

            - Who presents? (2:02)

            ## Transcript

            **Me** 0:42

            Hello.

            """)
    }

    @Test func theSavedPlaceOfTheMeetingComesBeforeTheOneTheAIHeard() {
        var located = session()
        located.placeName = "Valencia, Spain"
        let text = SessionExport.document(session: located, segments: [], notes: fullNotes, labels: labels, locale: english, timeZone: .gmt).markdown
        #expect(text.contains("**Place:** Valencia, Spain"))
        #expect(!text.contains("Madrid office"))
    }

    @Test func partsTheNotesDoNotHaveAreLeftOut() {
        let plain = NotesContent(summary: "Short.", decisions: [], actionItems: [], openQuestions: [])
        let text = SessionExport.document(session: session(), segments: [], notes: plain, labels: labels, locale: english, timeZone: .gmt).markdown
        #expect(text == """
            # Weekly planning

            Tuesday, 8 December 2026 · 14:00–14:45 · 45 min · Zoom

            ## Summary

            Short.

            ## Transcript

            """)
    }

    @Test func withoutNotesTheDocumentHasNoTranscriptHeading() {
        let text = SessionExport.document(session: session(), segments: [], notes: nil, labels: labels, locale: english, timeZone: .gmt).markdown
        #expect(!text.contains("## "))
    }

    @Test func documentWithoutAppOrEndTimeOmitsThem() {
        let text = SessionExport.document(
            session: session(appName: nil, endedAfter: nil), segments: [], labels: labels, locale: english, timeZone: .gmt).markdown
        #expect(text == "# Weekly planning\n\nTuesday, 8 December 2026 · 14:00\n")
    }

    @Test func hoursUseHourTimestamps() {
        let text = SessionExport.document(
            session: session(endedAfter: 7_500), segments: [segment(1, .system, 3_725_000, 3_730_000, "Late.")], labels: labels,
            locale: english, timeZone: .gmt).markdown
        #expect(text.contains("**Others** 1:02:05"))
        #expect(text.contains("14:00–16:05 · 2 hrs, 5 min · Zoom"))
    }

    @Test func fileNameStartsWithTheDayAndIsSafe() {
        #expect(SessionExport.fileName(for: session(), format: .markdown, timeZone: .gmt) == "2026-12-08 Weekly planning.md")
        #expect(SessionExport.fileName(for: session(title: "Q4/Plan: final"), format: .markdown, timeZone: .gmt) == "2026-12-08 Q4Plan final.md")
    }

    private func fullDocument(content: SessionExport.Content = .everything) -> ExportDocument {
        SessionExport.document(
            session: session(), segments: [segment(1, .microphone, 42_000, 45_000, "Hello.")], notes: fullNotes, content: content, labels: labels,
            locale: english, timeZone: .gmt)
    }

    @Test func plainTextHasTheStructureWithoutTheMarkers() {
        #expect(fullDocument().plainText == """
            Weekly planning
            Tuesday, 8 December 2026 · 14:00–14:45 · 45 min · Zoom

            Summary
            Pricing is settled.

            Who and where
            Participants
            - Anna Virtanen (Northwind)
            - Me

            Place: Madrid office

            Companies: Northwind, Zoom

            Topics
            - Pricing (0:27): The annual plan is chosen.

            Decisions
            - Launch with the annual plan. (0:27)

            Action items
            - Send the figures. — Owner: Anna · Due: today (0:27)
            - Book interviews.

            Open questions
            - Who presents? (2:02)

            Transcript
            Me 0:42
            Hello.

            """)
    }

    @Test func htmlHasHeadingsParagraphsAndListsAndEscapes() {
        let document = SessionExport.document(
            session: session(title: "Q&A <draft>"), segments: [segment(1, .system, 0, 1_000, "a < b & c > d")], notes: NotesContent(summary: "Tom & Jerry.", decisions: [], actionItems: [], openQuestions: []),
            labels: labels, locale: english, timeZone: .gmt)
        #expect(document.html == "<meta charset=\"utf-8\"><h1>Q&amp;A &lt;draft&gt;</h1><p>Tuesday, 8 December 2026 · 14:00–14:45 · 45 min · Zoom</p>"
            + "<h2>Summary</h2><p>Tom &amp; Jerry.</p><h2>Transcript</h2><p><strong>Others</strong> 0:00</p><p>a &lt; b &amp; c &gt; d</p>")
        #expect(fullDocument().html.contains("<ul><li>Anna Virtanen (Northwind)</li><li>Me</li></ul>"))
        #expect(fullDocument().html.contains("<ul><li><strong>Pricing</strong> (0:27): The annual plan is chosen.</li></ul>"))
    }

    @Test func notesOnlyHasNoTranscript() {
        let text = fullDocument(content: .notes).markdown
        #expect(text.contains("## Summary"))
        #expect(!text.contains("## Transcript"))
        #expect(!text.contains("Hello."))
    }

    @Test func transcriptOnlyHasNoNotes() {
        #expect(fullDocument(content: .transcript).markdown == """
            # Weekly planning

            Tuesday, 8 December 2026 · 14:00–14:45 · 45 min · Zoom

            **Me** 0:42

            Hello.

            """)
    }

    @Test func fileNameFollowsTheFormat() {
        #expect(SessionExport.fileName(for: session(), format: .markdown, timeZone: .gmt) == "2026-12-08 Weekly planning.md")
        #expect(SessionExport.fileName(for: session(), format: .plainText, timeZone: .gmt) == "2026-12-08 Weekly planning.txt")
    }

    @Test func formatsWriteTheirRendering() {
        let document = fullDocument()
        #expect(SessionExport.Format.markdown.text(of: document) == document.markdown)
        #expect(SessionExport.Format.plainText.text(of: document) == document.plainText)
    }

    @Test func durationsAreAbbreviatedAndLocalised() {
        #expect(SessionDuration.string(30, locale: english) == "30 secs")
        #expect(SessionDuration.string(2_700, locale: english) == "45 min")
        #expect(SessionDuration.string(0, locale: english) == "0 secs")
        #expect(SessionDuration.string(2_700, locale: Locale(identifier: "fi")).contains("45"))
    }

    @Test func clockTimeFormatsMinutesAndHours() {
        #expect(ClockTime.string(seconds: 0) == "0:00")
        #expect(ClockTime.string(seconds: 59.9) == "0:59")
        #expect(ClockTime.string(seconds: 3_605) == "1:00:05")
        #expect(ClockTime.string(seconds: -4) == "0:00")
        #expect(ClockTime.string(milliseconds: 125_000) == "2:05")
    }
}
