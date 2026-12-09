// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A recording, its notes when it has any, and its transcript as an `ExportDocument`. Pure: nothing is read or written here.
public enum SessionExport {
    /// What of a recording goes into the document.
    public enum Content: Sendable {
        /// The notes when the recording has any, then the transcript.
        case everything
        /// The notes only.
        case notes
        /// The transcript only.
        case transcript
    }

    /// A file format a document can be saved in.
    public enum Format: Sendable, CaseIterable {
        case markdown
        case plainText

        public var fileExtension: String {
            switch self {
            case .markdown: "md"
            case .plainText: "txt"
            }
        }

        public func text(of document: ExportDocument) -> String {
            switch self {
            case .markdown: document.markdown
            case .plainText: document.plainText
            }
        }
    }

    public struct Labels: Sendable, Equatable {
        public var me: String
        public var others: String
        public var transcript: String
        public var summary: String
        public var whoAndWhere: String
        public var participants: String
        public var place: String
        public var companies: String
        public var topics: String
        public var decisions: String
        public var actionItems: String
        public var openQuestions: String
        /// Formats with one `%@` for the name or the date: "Owner: %@" and "Due: %@".
        public var ownerFormat: String
        public var dueFormat: String

        public init(
            me: String, others: String, transcript: String, summary: String, whoAndWhere: String, participants: String, place: String,
            companies: String, topics: String, decisions: String, actionItems: String, openQuestions: String, ownerFormat: String,
            dueFormat: String
        ) {
            self.me = me
            self.others = others
            self.transcript = transcript
            self.summary = summary
            self.whoAndWhere = whoAndWhere
            self.participants = participants
            self.place = place
            self.companies = companies
            self.topics = topics
            self.decisions = decisions
            self.actionItems = actionItems
            self.openQuestions = openQuestions
            self.ownerFormat = ownerFormat
            self.dueFormat = dueFormat
        }

        func label(for track: Segment.Track) -> String {
            track == .microphone ? me : others
        }
    }

    /// `notes`, when the recording has any, are written above the transcript in the order the Library shows them: summary, who and
    /// where, topics, decisions, action items and open questions. Parts the notes do not have are left out.
    public static func document(
        session: Session, segments: [Segment], notes: NotesContent? = nil, content: Content = .everything, labels: Labels,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) -> ExportDocument {
        var blocks: [ExportDocument.Block] = [
            .title(session.title), .paragraph([.init(details(of: session, locale: locale, timeZone: timeZone))]),
        ]
        if content != .transcript, let notes {
            blocks += notesBlocks(notes, session: session, labels: labels)
            if content == .everything { blocks.append(.heading(labels.transcript)) }
        }
        if content != .notes {
            for paragraph in TranscriptParagraph.merging(segments) {
                blocks += [
                    .label([.init(labels.label(for: paragraph.track), isBold: true), .init(" " + ClockTime.string(milliseconds: paragraph.startMs))]),
                    .paragraph([.init(paragraph.text)]),
                ]
            }
        }
        return ExportDocument(blocks: blocks)
    }

    private static func notesBlocks(_ notes: NotesContent, session: Session, labels: Labels) -> [ExportDocument.Block] {
        typealias Run = ExportDocument.Run
        var blocks: [ExportDocument.Block] = []
        func section(_ title: String, _ body: [ExportDocument.Block]) {
            if !body.isEmpty { blocks += [.heading(title)] + body }
        }
        func time(_ startMs: Int?) -> String { startMs.map { " (\(ClockTime.string(milliseconds: $0)))" } ?? "" }
        section(labels.summary, notes.summary.isEmpty ? [] : [.paragraph([Run(notes.summary)])])
        var who: [ExportDocument.Block] = []
        if !notes.participants.isEmpty {
            who.append(.label([Run(labels.participants, isBold: true)]))
            who.append(.list(notes.participants.map { [Run($0.name + ($0.detail.map { " (\($0))" } ?? ""))] }))
        }
        if let place = session.placeName ?? session.eventLocation ?? notes.placeMentioned {
            who.append(.paragraph([Run("\(labels.place):", isBold: true), Run(" \(place)")]))
        }
        if !notes.companies.isEmpty {
            who.append(.paragraph([Run("\(labels.companies):", isBold: true), Run(" \(notes.companies.joined(separator: ", "))")]))
        }
        section(labels.whoAndWhere, who)
        section(
            labels.topics,
            notes.topics.isEmpty
                ? []
                : [.list(notes.topics.map { [Run($0.title, isBold: true), Run(time($0.startMs) + ($0.summary.isEmpty ? "" : ": \($0.summary)"))] })])
        section(labels.decisions, notes.decisions.isEmpty ? [] : [.list(notes.decisions.map { [Run($0.text + time($0.startMs))] })])
        section(
            labels.actionItems,
            notes.actionItems.isEmpty
                ? []
                : [
                    .list(
                        notes.actionItems.map { item in
                            let extra = [
                                item.owner.map { String(format: labels.ownerFormat, $0) }, item.due.map { String(format: labels.dueFormat, $0) },
                            ].compactMap { $0 }
                            return [Run(item.text + (extra.isEmpty ? "" : " — \(extra.joined(separator: " · "))") + time(item.startMs))]
                        })
                ])
        section(labels.openQuestions, notes.openQuestions.isEmpty ? [] : [.list(notes.openQuestions.map { [Run($0.text + time($0.startMs))] })])
        return blocks
    }

    /// The file name offered when saving: `2026-12-08 Weekly planning.md`, or `.txt` for plain text.
    public static func fileName(for session: Session, format: Format, timeZone: TimeZone = .current) -> String {
        let day = session.startedAt.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
        let title = StorageLocation.sanitize(session.title)
        return "\(day) \(title).\(format.fileExtension)"
    }

    private static func details(of session: Session, locale: Locale, timeZone: TimeZone) -> String {
        var parts = [session.startedAt.formatted(dateStyle(locale, timeZone))]
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone)
        if let end = session.endedAt {
            parts.append("\(session.startedAt.formatted(time))–\(end.formatted(time))")
            parts.append(SessionDuration.string(end.timeIntervalSince(session.startedAt), locale: locale))
        } else {
            parts.append(session.startedAt.formatted(time))
        }
        if let app = session.appName { parts.append(app) }
        return parts.joined(separator: " · ")
    }

    private static func dateStyle(_ locale: Locale, _ timeZone: TimeZone) -> Date.FormatStyle {
        Date.FormatStyle(date: .complete, time: .omitted, locale: locale, timeZone: timeZone)
    }
}

public enum SessionDuration {
    /// `45 min`, `1 h 5 min`, `30 s`: abbreviated and in the language of `locale`.
    public static func string(_ interval: TimeInterval, locale: Locale = .current) -> String {
        let seconds = max(interval, 0)
        let allowed: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(seconds.rounded()).formatted(
            .units(allowed: allowed, width: .abbreviated, maximumUnitCount: 2, zeroValueUnits: .hide).locale(locale))
    }
}
