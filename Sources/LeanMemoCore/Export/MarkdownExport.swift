// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A recording and its transcript as a Markdown document. Pure: nothing is read or written here.
public enum MarkdownExport {
    public struct Labels: Sendable, Equatable {
        public var me: String
        public var others: String

        public init(me: String, others: String) {
            self.me = me
            self.others = others
        }

        func label(for track: Segment.Track) -> String {
            track == .microphone ? me : others
        }
    }

    public static func document(
        session: Session, segments: [Segment], labels: Labels, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        var lines = ["# \(session.title)", "", details(of: session, locale: locale, timeZone: timeZone)]
        for paragraph in TranscriptParagraph.merging(segments) {
            lines += ["", "**\(labels.label(for: paragraph.track))** \(ClockTime.string(milliseconds: paragraph.startMs))", "", paragraph.text]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The file name offered when saving: `2026-12-08 Weekly planning.md`.
    public static func fileName(for session: Session, timeZone: TimeZone = .current) -> String {
        let day = session.startedAt.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
        let title = StorageLocation.sanitize(session.title)
        return "\(day) \(title).md"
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
