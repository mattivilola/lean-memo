// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The release notes in `CHANGELOG.md`: a `## Unreleased` section, then `## 1.2.3 - 2026-12-08` sections of bullet points.
/// The release script reads the same file, so what a person sees in the app is what the GitHub release says.
public struct Changelog: Equatable, Sendable {
    public struct Release: Equatable, Identifiable, Sendable {
        public let version: AppVersion
        /// The release day, shown without a time zone.
        public let date: Date?
        /// One entry per bullet point. Bold and link markup is kept as Markdown.
        public let notes: [String]

        public var id: String { version.description }
    }

    /// Released versions, newest first. `Unreleased` and headings that are not a version are skipped.
    public let releases: [Release]

    public init(markdown: String) {
        var releases: [Release] = []
        var heading: (version: AppVersion, date: Date?)?
        var notes: [String] = []
        func finish() {
            if let heading, !notes.isEmpty { releases.append(Release(version: heading.version, date: heading.date, notes: notes)) }
            notes = []
        }
        for line in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.hasPrefix("## ") {
                finish()
                heading = Self.parseHeading(line.dropFirst(3))
            } else if heading != nil {
                if line.hasPrefix("- ") {
                    notes.append(line.dropFirst(2).trimmingCharacters(in: .whitespaces))
                } else if line.hasPrefix("  "), !notes.isEmpty, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    notes[notes.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
                }
            }
        }
        finish()
        self.releases = releases.sorted { $0.version > $1.version }
    }

    public func release(for version: AppVersion) -> Release? {
        releases.first { $0.version == version }
    }

    private static func parseHeading(_ text: Substring) -> (version: AppVersion, date: Date?)? {
        let parts = text.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard let first = parts.first, let version = AppVersion(String(first)) else { return nil }
        guard parts.count == 3, parts[1] == "-" else { return (version, nil) }
        return (version, date(String(parts[2])))
    }

    private static func date(_ text: String) -> Date? {
        let fields = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard fields.count == 3, let year = fields[0], let month = fields[1], let day = fields[2] else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let date = calendar.date(from: components), calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: year, month: month, day: day) else { return nil }
        return date
    }
}

extension AppSettings {
    /// Records the version that is starting and says whether to show What's New: only when the app was started before
    /// and its version has gone up since. The very first launch, a restart and a downgrade stay quiet.
    public func recordLaunch(of version: AppVersion) -> Bool {
        let previous = lastLaunchedVersion.flatMap(AppVersion.init)
        lastLaunchedVersion = version.description
        guard let previous else { return false }
        return version > previous
    }
}
