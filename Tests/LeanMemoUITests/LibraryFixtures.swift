// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
@testable import LeanMemoCore
@testable import LeanMemoUI

/// An invented library, for tests and for the pictures of the Library window.
enum LibraryFixtures {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// Tuesday 8 December 2026, 16:30 UTC.
    static let now = Date(timeIntervalSince1970: 1_796_747_400)

    private static func day(_ daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
        let start = calendar.startOfDay(for: now)
        let shifted = calendar.date(byAdding: .day, value: -daysAgo, to: start) ?? start
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: shifted) ?? shifted
    }

    private static func session(
        _ id: Int64, _ title: String, app: String?, _ started: Date, minutes: Int?, status: Session.Status = .done,
        audio: Bool = true, transcript: Session.TranscriptStatus = .done
    ) -> SessionSummary {
        SessionSummary(
            id: id, kind: app == nil ? .note : .meeting, appName: app, title: title, startedAt: started,
            endedAt: minutes.map { started.addingTimeInterval(TimeInterval($0 * 60)) }, status: status, hasAudio: audio,
            transcriptStatus: transcript)
    }

    static let planning = session(7, "Weekly planning", app: "Microsoft Teams", day(0, 10, 0), minutes: 42)

    /// `planning` as it is when the Mac's location was saved with it.
    static let planningInValencia: SessionSummary = {
        var summary = planning
        summary.placeName = "Valencia, Spain"
        summary.eventLocation = "Room 4"
        return summary
    }()

    /// `planning` as it is when a calendar event with a place was found and the location was not saved.
    static let planningInARoom: SessionSummary = {
        var summary = planning
        summary.eventLocation = "Room 4, Madrid office"
        return summary
    }()

    static let sessions: [SessionSummary] = [
        session(9, "Design review", app: "Microsoft Teams", day(0, 16, 5), minutes: nil, status: .recording, transcript: .none),
        session(8, "Supplier call", app: "Zoom", day(0, 14, 0), minutes: 41, transcript: .failed),
        planning,
        session(6, "Note", app: nil, day(0, 8, 45), minutes: 5, status: .interrupted),
        session(5, "Customer interview", app: "Zoom", day(1, 17, 0), minutes: 52),
        session(4, "Note", app: nil, day(1, 11, 10), minutes: 3, transcript: .running),
        session(3, "Quarterly review", app: "Webex", day(8, 14, 0), minutes: 72, audio: false),
        session(2, "Budget kickoff", app: "Microsoft Teams", day(380, 9, 30), minutes: 35),
        session(1, "Note", app: nil, day(381, 18, 5), minutes: 2),
    ]

    private static func segment(_ id: Int64, _ track: Segment.Track, _ start: Int, _ end: Int, _ text: String) -> Segment {
        Segment(id: id, sessionID: 7, track: track, startMs: start * 1000, endMs: end * 1000, text: text, language: "en")
    }

    /// The transcript of `planning`.
    static let segments: [Segment] = [
        segment(1, .system, 3, 9, "Good morning everyone. Thanks for joining, let’s keep this to forty minutes."),
        segment(2, .microphone, 10, 16, "Morning. I’ll start with the launch checklist, since two items are still open."),
        segment(3, .microphone, 16, 24, "The press kit is ready for review, and the pricing page waits for a final number."),
        segment(4, .system, 27, 36, "Pricing is settled. We’re going with the annual plan at the lower tier, and I’ll send the figures today."),
        segment(5, .system, 36, 40, "Can someone confirm the new support hours?"),
        segment(6, .microphone, 43, 52, "Support will cover nine to six on weekdays from the first of January, with email only on weekends."),
        segment(7, .system, 55, 63, "Great. Then the remaining risk is the onboarding video. Who owns it?"),
        segment(8, .microphone, 66, 71, "That’s mine. A first cut will be ready on Thursday."),
        segment(9, .microphone, 72, 80, "I need two screen recordings from the product team to finish it."),
        segment(10, .system, 83, 92, "We’ll send them tomorrow morning. Let’s also agree who presents at the all-hands on the fifteenth."),
        segment(11, .system, 93, 98, "I suggest we split it: product first, then the launch plan."),
        segment(12, .microphone, 101, 108, "Works for me. I’ll take the launch plan and keep it under ten minutes."),
        segment(13, .system, 111, 119, "Perfect. Last thing: the customer interviews. Five are booked, and we need three more by Friday."),
        segment(14, .microphone, 122, 131, "I can book two more this week. The remaining one depends on the Zoom slot from the partner team."),
        segment(15, .system, 134, 140, "Good. I’ll follow up with them directly. Thanks, everyone."),
    ]

    static var paragraphs: [TranscriptParagraph] { TranscriptParagraph.merging(segments) }

    private static func line(_ id: Int64, _ session: Int64, _ track: Segment.Track, _ start: Int, _ end: Int, _ text: String) -> Segment {
        Segment(id: id, sessionID: session, track: track, startMs: start * 1000, endMs: end * 1000, text: text, language: "en")
    }

    /// Other transcripts of the invented library, which the search pictures look into. `planning` has a different one here, about a budget.
    static let searchTranscripts: [Int64: [Segment]] = [
        7: [
            line(1, 7, .system, 4, 10, "Morning everyone. Quick one today: the launch budget, then the schedule."),
            line(2, 7, .microphone, 11, 19, "Sure. We are at eighty-two percent of the marketing budget with six weeks to go, so there is room, but not much."),
            line(3, 7, .system, 22, 30, "What is eating most of it?"),
            line(4, 7, .microphone, 32, 44, "Paid ads in the last two weeks. If we pause the second campaign we get back about nine thousand, and the budget stays on track."),
            line(5, 7, .system, 47, 55, "I would rather keep it running and cut the event instead."),
            line(6, 7, .microphone, 58, 66, "The event is already paid for. Cancelling costs us the deposit."),
            line(7, 7, .system, 70, 81, "Fair. Then let’s keep both and ask finance whether the Q1 budget can absorb the difference."),
            line(8, 7, .microphone, 84, 91, "I’ll write that up today. It needs a number, so I’ll pull the actual spend first."),
            line(9, 7, .system, 95, 102, "Good. Anything blocking the onboarding video?"),
            line(10, 7, .microphone, 105, 113, "Only the screen recordings. I’ll have them by Thursday."),
            line(11, 7, .system, 116, 122, "Great. Let’s also confirm who owns the budget report for the board meeting."),
            line(12, 7, .microphone, 125, 131, "I can take it. The budget view in the spreadsheet is almost ready."),
            line(13, 7, .system, 134, 140, "Perfect, thanks everyone."),
        ],
        5: [
            line(1, 5, .system, 5, 12, "So how do you decide on a tool like this? Is there a budget set aside each year?"),
            line(2, 5, .microphone, 15, 26, "Not really. Each team asks for what it needs, and the owner of the cost centre signs it off."),
        ],
        3: [
            line(1, 3, .system, 8, 16, "Revenue is on plan for the quarter, but the travel budget is already used up."),
            line(2, 3, .microphone, 20, 27, "Let’s move the training budget to next quarter."),
            line(3, 3, .system, 40, 46, "Agreed. I will update the budget sheet after this call."),
        ],
        2: [
            line(1, 2, .system, 3, 9, "Welcome all. Today is about how we plan the year, not about numbers yet."),
            line(2, 2, .microphone, 12, 22, "First question: do we start from last year’s budget or from zero?"),
            line(3, 2, .system, 25, 34, "I would start from zero for marketing and keep the rest as it was."),
            line(4, 2, .microphone, 60, 70, "Then every team brings a one-page budget proposal to the next meeting."),
            line(5, 2, .system, 90, 99, "Good. Deadline for the budget proposals is the end of the month."),
        ],
        1: [
            line(1, 1, .microphone, 4, 14, "Remember to send the revised budget to the accountant before Friday."),
        ],
    ]

    /// What the transcript search finds in `searchTranscripts` for `query`, as the app computes it from its index.
    static func matches(for query: SearchQuery) -> [Int64: TranscriptMatch] {
        guard !query.indexedTerms.isEmpty else { return [:] }
        var result: [Int64: TranscriptMatch] = [:]
        for (id, segments) in searchTranscripts {
            let hits = segments.filter { TextMatches.contains($0.text, allOf: query.indexedTerms) }.sorted { $0.startMs < $1.startMs }
            if let first = hits.first { result[id] = TranscriptMatch(count: hits.count, firstStartMs: first.startMs, firstText: first.text) }
        }
        return result
    }

    /// The Library with `filter` typed into the search field and the transcript of `selected` taken from `searchTranscripts`.
    /// `currentMatch` is the position of the match the person has stepped to.
    static func searchState(
        filter: String, selected: SessionSummary? = planning, currentMatch: Int = 0, tab: DetailTab = .transcript,
        screenshots: ScreenshotsState = ScreenshotsState(), screenshotMatches: [Int64: ScreenshotMatch] = [:]
    ) -> LibraryState {
        let query = SearchQuery(filter)
        return state(
            selected: selected, filter: filter, matches: matches(for: query), segments: selected.flatMap { searchTranscripts[$0.id] } ?? [],
            currentMatch: currentMatch, tab: tab, screenshots: screenshots, screenshotMatches: screenshotMatches)
    }

    /// The notes of `planning`, as the AI wrote them.
    static let notes = SessionNotes(
        sessionID: 7,
        content: NotesContent(
            title: "Weekly planning: launch checklist",
            summary: "The team went through the launch checklist. Pricing is settled on the annual plan at the lower tier, support hours are fixed, and the onboarding video is the one open risk.",
            participants: [
                .init(name: "Anna Virtanen", detail: "Product, Northwind"),
                .init(name: "Jorge Ruiz", detail: "Marketing"),
                .init(name: "Me", detail: nil),
            ],
            topics: [
                .init(title: "Pricing", summary: "The annual plan at the lower tier is chosen, and the figures go out the same day.", startMs: 27_000),
                .init(title: "Support hours", summary: "Nine to six on weekdays from 1 January, email only on weekends.", startMs: 43_000),
                .init(title: "Onboarding video", summary: "The first cut is ready on Thursday, and two screen recordings are still needed.", startMs: 66_000),
            ],
            decisions: [
                .init(text: "Launch with the annual plan at the lower tier.", startMs: 27_000),
                .init(text: "Support covers nine to six on weekdays from 1 January, with email only on weekends.", startMs: 43_000),
                .init(text: "Product presents first at the all-hands, then the launch plan.", startMs: 93_000),
            ],
            actionItems: [
                .init(text: "Send the pricing figures.", owner: "Anna", due: "today", startMs: 27_000),
                .init(text: "Finish the first cut of the onboarding video.", owner: "Me", due: "Thursday", startMs: 66_000),
                .init(text: "Send two screen recordings to finish the video.", owner: nil, due: nil, startMs: 83_000),
            ],
            openQuestions: [.init(text: "Is the Zoom slot from the partner team confirmed for the last customer interview?", startMs: 122_000)],
            companies: ["Northwind", "Zoom"], placeMentioned: "Madrid office"),
        model: "gpt-6-luna", endpointHost: "api.openai.com", isLocal: false, createdAt: now)

    /// The notes of `planning` as they were written before the full template: a summary, decisions, action items and open questions.
    static let plainNotes = SessionNotes(
        sessionID: 7,
        content: NotesContent(
            summary: notes.content.summary, decisions: notes.content.decisions,
            actionItems: [.init(text: "Send the pricing figures.", owner: "Anna", startMs: 27_000)],
            openQuestions: notes.content.openQuestions),
        model: "gpt-6-luna", endpointHost: "api.openai.com", isLocal: false, createdAt: now)

    /// The notes of `planning`, written by a model on this Mac.
    static let localNotes = SessionNotes(
        sessionID: 7, content: notes.content, model: "llama-4-8b", endpointHost: "localhost", isLocal: true, createdAt: now)

    private static func shot(
        _ id: Int64, _ seconds: Int, _ origin: Screenshot.Origin, text: String?, description: ScreenshotDescription? = nil,
        source: AISource? = nil, size: CGSize = CGSize(width: 1_280, height: 800)
    ) -> Screenshot {
        var screenshot = Screenshot(
            id: id, sessionID: 7, takenAt: day(0, 10, 0).addingTimeInterval(TimeInterval(seconds)), offsetMs: seconds * 1_000,
            relativePath: "demo/shot-\(id).heic", width: Int(size.width), height: Int(size.height), displayName: "Built-in Display", text: text,
            textStatus: text == nil ? .pending : .done, origin: origin)
        if let description {
            screenshot.description = description
            screenshot.descriptionText = description.searchText
            screenshot.descriptionModel = source?.model
            screenshot.descriptionHost = source?.host
            screenshot.descriptionIsLocal = source?.isLocal
            screenshot.describedAt = now
        }
        return screenshot
    }

    private static let describer = AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false)

    /// The screenshots of `planning` that the AI described.
    static let describedScreenshots: [Screenshot] = [
        shot(
            101, 3, .start, text: "Launch checklist\nPress kit: ready for review\nPricing page: waiting for a final number\nOnboarding video: in progress",
            description: ScreenshotDescription(
                kind: .slide, app: "Keynote", title: "Launch checklist",
                description: "A slide listing four launch items with their status: the press kit is ready for review, the pricing page waits for a final number and the onboarding video is in progress.",
                people: [], companies: ["Northwind"], keywords: ["launch", "checklist", "press kit"]),
            source: describer),
        shot(
            102, 29, .manual, text: "Plan | Tier | Price\nAnnual | Lower | 490 €\nAnnual | Higher | 790 €\nMonthly | Lower | 59 €",
            description: ScreenshotDescription(
                kind: .spreadsheet, app: "Numbers", title: "Pricing plans",
                description: "A spreadsheet comparing three pricing plans. The annual plan at the lower tier costs 490 euros a year and is the cheapest of the three. The annual plan at the higher tier costs 790 euros and the monthly plan at the lower tier costs 59 euros a month.",
                people: [], companies: [], keywords: ["pricing", "annual plan", "tier"]),
            source: describer),
        shot(
            103, 480, .timed, text: "Anna Virtanen\nJorge Ruiz\nMia Lindqvist\nNorthwind weekly planning",
            description: ScreenshotDescription(
                kind: .videoCall, app: "Microsoft Teams", title: "Weekly planning",
                description: "A video call with three participants in a grid. The meeting is called Northwind weekly planning.",
                people: ["Anna Virtanen", "Jorge Ruiz", "Mia Lindqvist"], companies: ["Northwind"], keywords: ["call"]),
            source: describer),
    ]

    /// A screenshot that has its text but no description, and one that is not read yet.
    static let undescribedScreenshots: [Screenshot] = [
        shot(104, 900, .change, text: "Customer interviews\nBooked: 5\nNeeded by Friday: 3 more"),
        shot(105, 1_320, .manual, text: nil, size: CGSize(width: 900, height: 900)),
    ]

    private static func url(_ screenshot: Screenshot) -> URL { URL(filePath: "/demo/\(screenshot.relativePath)") }

    /// What the Screenshots tab shows for `planning`.
    static func screenshotsState(
        _ screenshots: [Screenshot] = describedScreenshots, activity: [Int64: DescriptionActivity] = [:], canDescribe: Bool = true,
        terms: [String] = []
    ) -> ScreenshotsState {
        let matching = ScreenshotsState.matchingIDs(in: screenshots, terms: terms)
        return ScreenshotsState(
            cards: screenshots.map {
                ScreenshotCard(screenshot: $0, url: url($0), activity: $0.id.flatMap { activity[$0] }, isMatch: $0.id.map(matching.contains) ?? false)
            }, canDescribe: canDescribe)
    }

    /// Puts demo pictures in the cache the Screenshots tab reads, so the tab shows them without any file.
    @MainActor static func installDemoPictures() {
        let accents: [(red: CGFloat, green: CGFloat, blue: CGFloat)] = [(0.39, 0.20, 0.68), (0.13, 0.50, 0.36), (0.80, 0.36, 0.20), (0.15, 0.40, 0.75), (0.55, 0.25, 0.45)]
        for (index, screenshot) in (describedScreenshots + undescribedScreenshots).enumerated() {
            guard screenshot.id != 105, let image = testPicture(accent: accents[index % accents.count], width: screenshot.width, height: screenshot.height)
            else { continue }
            ThumbnailCache.store(image, for: url(screenshot))
        }
    }

    /// The answer to a question about all meetings.
    static let answer: AskState.Phase = .answered(
        [
            AskStatement(
                text: "Pricing was settled on the annual plan at the lower tier, and the figures were to be sent the same day.",
                citations: [AskCitation(sessionID: 7, title: "Weekly planning", date: day(0, 10, 0), startMs: 27_000)]),
            AskStatement(
                text: "The budget was discussed twice: the marketing budget was at 82 percent, and finance was to be asked about Q1.",
                citations: [
                    AskCitation(sessionID: 2, title: "Budget kickoff", date: day(380, 9, 30), startMs: 12_000),
                    AskCitation(sessionID: 7, title: "Weekly planning", date: day(0, 10, 0), startMs: 70_000),
                ]),
            AskStatement(
                text: "The pricing table shown on screen lists the annual plan at the lower tier as the cheapest option.",
                citations: [AskCitation(sessionID: 7, title: "Weekly planning", date: day(0, 10, 0), startMs: 27_000, screenshotID: 102)]),
        ], AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false))

    /// The Library with the Ask view in the detail column.
    static func askState(phase: AskState.Phase = .empty, question: String = "", connected: Bool = true, scope: AskScope = .allMeetings, meeting: SessionSummary? = planning) -> LibraryState {
        var library = state()
        library.isAskShown = true
        library.ask = AskState(isConnected: connected, phase: phase, question: question, scope: scope, meeting: meeting)
        return library
    }

    static func state(
        selected: SessionSummary? = planning, filter: String = "", transcript: TranscriptState? = nil, player: PlayerAvailability = .ready,
        rows: [SessionSummary] = sessions, matches: [Int64: TranscriptMatch] = [:], segments: [Segment] = segments, currentMatch: Int = 0,
        tab: DetailTab = .transcript, notes: NotesState = .none, attendees: [String] = [], screenshots: ScreenshotsState = ScreenshotsState(),
        screenshotMatches: [Int64: ScreenshotMatch] = [:]
    ) -> LibraryState {
        let query = SearchQuery(filter)
        let detail = selected.map { session in
            let transcript = transcript ?? TranscriptState(session: session, segments: segments, progress: nil)
            var search: TranscriptSearch?
            if case .ready(let paragraphs) = transcript {
                search = TranscriptSearch(
                    terms: query.indexedTerms, paragraphIDs: TranscriptSearch.matchingIDs(in: paragraphs, terms: query.indexedTerms),
                    currentIndex: currentMatch)
            }
            return LibraryDetail(
                session: session, transcript: transcript, player: player, search: search, notes: notes, attendees: attendees,
                screenshots: screenshots)
        }
        return LibraryState(
            sections: LibrarySection.make(rows: rows, query: query, matches: matches, screenshotMatches: screenshotMatches, calendar: calendar),
            hasSessions: !rows.isEmpty, filter: filter, query: query, matches: matches, screenshotMatches: screenshotMatches, selectedID: selected?.id, detail: detail, detailTab: tab, now: now, calendar: calendar)
    }

    static var noActions: LibraryActions { LibraryActions(
        select: { _ in }, setFilter: { _ in }, rename: { _, _ in }, showInFinder: { _ in }, export: { _, _ in }, copy: { _, _, _ in }, transcribeAgain: { _ in },
        delete: { _ in }, togglePlayback: {}, seek: { _ in }, skip: { _ in }, playFrom: { _ in }, setSpeed: { _ in }, setBalance: { _ in },
        nextMatch: {}, previousMatch: {}, setTab: { _ in }, writeNotes: { _ in }, setAIExcluded: { _, _ in }, showAISettings: {},
        setAskShown: { _ in }, ask: { _, _ in }, cancelAsk: {}, openCitation: { _ in }, revealInTranscript: { _ in }, openScreenshot: { _ in },
        showScreenshotInFinder: { _ in }, describeScreenshot: { _ in }, showRecordingSettings: {}) }
}
