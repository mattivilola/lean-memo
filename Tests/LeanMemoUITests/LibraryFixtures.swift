// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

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

    static func state(
        selected: SessionSummary? = planning, filter: String = "", transcript: TranscriptState? = nil, player: PlayerAvailability = .ready,
        rows: [SessionSummary] = sessions
    ) -> LibraryState {
        let detail = selected.map { session in
            LibraryDetail(
                session: session, transcript: transcript ?? TranscriptState(session: session, segments: segments, progress: nil),
                player: player)
        }
        return LibraryState(
            sections: LibrarySection.make(rows: rows, filter: filter, calendar: calendar), hasSessions: !rows.isEmpty, filter: filter,
            selectedID: selected?.id, detail: detail, now: now, calendar: calendar)
    }

    static var noActions: LibraryActions { LibraryActions(
        select: { _ in }, setFilter: { _ in }, rename: { _, _ in }, showInFinder: { _ in }, exportMarkdown: { _ in }, transcribeAgain: { _ in },
        delete: { _ in }, togglePlayback: {}, seek: { _ in }, skip: { _ in }, playFrom: { _ in }, setSpeed: { _ in }, setBalance: { _ in }) }
}
