// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct ChangelogTests {
    private let sample = """
        # Changelog

        Intro text that belongs to no release.

        ## Unreleased

        - Not shipped yet.

        ## 0.2.0 - 2026-12-20

        - **Bold** and a [link](https://leanmemo.com).
        - A long note that wraps
          onto a second line.

        ## 0.10.0 - 2026-12-30
        - Sorted by version, not by text.

        ## 0.1.0 - 2026-12-08

        - First release.
        """

    private func version(_ text: String) throws -> AppVersion { try #require(AppVersion(text)) }

    @Test func parsesReleasesNewestFirstAndSkipsUnreleased() throws {
        let changelog = Changelog(markdown: sample)
        #expect(changelog.releases.map(\.version.description) == ["0.10.0", "0.2.0", "0.1.0"])
        #expect(changelog.releases.map(\.id) == ["0.10.0", "0.2.0", "0.1.0"])
    }

    @Test func keepsBulletsAsMarkdownAndJoinsWrappedLines() throws {
        let release = try #require(Changelog(markdown: sample).release(for: version("0.2.0")))
        #expect(release.notes == ["**Bold** and a [link](https://leanmemo.com).", "A long note that wraps onto a second line."])
    }

    @Test func parsesTheReleaseDay() throws {
        let release = try #require(Changelog(markdown: sample).release(for: version("0.1.0")))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        #expect(release.date.map { calendar.dateComponents([.year, .month, .day], from: $0) } == DateComponents(year: 2026, month: 12, day: 8))
    }

    @Test func aHeadingWithoutAValidDateStillCountsAsARelease() throws {
        let changelog = Changelog(markdown: "## 0.3.0\n- A\n\n## 0.2.0 - 2026-02-31\n- B\n\n## 0.1.0 - soon\n- C\n")
        #expect(changelog.releases.map(\.version.description) == ["0.3.0", "0.2.0", "0.1.0"])
        #expect(changelog.releases.allSatisfy { $0.date == nil })
    }

    @Test func skipsSectionsWithoutNotesAndHeadingsThatAreNotVersions() {
        let changelog = Changelog(markdown: "## 0.2.0 - 2026-12-20\n\n## Future ideas\n- Nothing\n\n## 0.1.0 - 2026-12-08\n- One\n")
        #expect(changelog.releases.map(\.version.description) == ["0.1.0"])
    }

    @Test func findsAReleaseByVersion() throws {
        let changelog = Changelog(markdown: sample)
        #expect(try changelog.release(for: version("0.1.0"))?.notes == ["First release."])
        #expect(try changelog.release(for: version("9.9.9")) == nil)
    }

    @Test func emptyTextHasNoReleases() {
        #expect(Changelog(markdown: "").releases.isEmpty)
    }

    @Test func theShippedChangelogParses() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appending(path: "CHANGELOG.md"), encoding: .utf8)
        let changelog = Changelog(markdown: text)
        #expect(text.contains("## Unreleased"))
        for release in changelog.releases { #expect(release.date != nil, "\(release.version)") }
    }
}

@Suite struct WhatsNewRuleTests {
    private func withSettings(_ body: (AppSettings) throws -> Void) throws {
        let name = "LeanMemoTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(AppSettings(defaults: defaults))
    }

    /// Starts the app as `text` and says whether What's New should show.
    private func launch(_ settings: AppSettings, _ text: String) throws -> Bool {
        settings.recordLaunch(of: try #require(AppVersion(text)))
    }

    @Test func theFirstLaunchNeverShowsAndRemembersTheVersion() throws {
        try withSettings { settings in
            #expect(settings.lastLaunchedVersion == nil)
            let shown = try launch(settings, "0.1.0")
            #expect(!shown)
            #expect(settings.lastLaunchedVersion == "0.1.0")
        }
    }

    @Test func showsOncePerNewVersion() throws {
        try withSettings { settings in
            _ = try launch(settings, "0.1.0")
            let upgraded = try launch(settings, "0.1.1")
            let restarted = try launch(settings, "0.1.1")
            let upgradedAgain = try launch(settings, "0.2.0")
            #expect(upgraded)
            #expect(!restarted)
            #expect(upgradedAgain)
        }
    }

    @Test func aDowngradeStaysQuietButIsRemembered() throws {
        try withSettings { settings in
            _ = try launch(settings, "0.2.0")
            let shown = try launch(settings, "0.1.0")
            #expect(!shown)
            #expect(settings.lastLaunchedVersion == "0.1.0")
        }
    }

    @Test func anUnreadableStoredVersionCountsAsAFirstLaunch() throws {
        try withSettings { settings in
            settings.lastLaunchedVersion = "garbage"
            let shown = try launch(settings, "0.1.0")
            #expect(!shown)
            #expect(settings.lastLaunchedVersion == "0.1.0")
        }
    }
}
