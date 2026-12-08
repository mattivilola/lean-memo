// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

/// The release notes of the running version on top and those of the older versions below, in the look of the Settings panes.
public struct WhatsNewView: View {
    public static let size = CGSize(width: SettingsLayout.paneWidth, height: 520)

    private let releases: [Changelog.Release]
    private let t = Strings()
    @Environment(\.locale) private var locale

    /// `current` is the running version. Releases newer than it are left out; without it every release is shown.
    public init(changelog: Changelog, current: AppVersion?) {
        releases = changelog.releases.filter { release in current.map { release.version <= $0 } ?? true }
    }

    public var body: some View {
        Form {
            if releases.isEmpty {
                Section { Text(t("whatsNew.empty")).foregroundStyle(.secondary) }
            }
            ForEach(releases) { release in
                Section {
                    ForEach(Array(release.notes.enumerated()), id: \.offset) { _, note in
                        NoteRow(markdown: note)
                    }
                } header: {
                    ReleaseHeader(release: release, isCurrent: release.id == releases.first?.id, locale: locale)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(BrandColor.accent)
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

private struct ReleaseHeader: View {
    let release: Changelog.Release
    let isCurrent: Bool
    let locale: Locale
    private let t = Strings()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(t("whatsNew.version", release.version.description))
                    .font(isCurrent ? .title2.weight(.semibold) : .headline)
                Spacer(minLength: 8)
                if let date = release.date {
                    Text(date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale, timeZone: .gmt)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if isCurrent {
                Text(t("whatsNew.current"))
                    .font(.callout)
                    .foregroundStyle(BrandColor.accent)
            }
        }
        .textCase(nil)
        .foregroundStyle(.primary)
        .padding(.top, isCurrent ? 0 : 8)
    }
}

/// One bullet point. Bold text and links in the notes are shown; anything else is plain text.
private struct NoteRow: View {
    let markdown: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•")
                .foregroundStyle(BrandColor.accent)
                .accessibilityHidden(true)
            Text(attributed)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var attributed: AttributedString {
        (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(markdown)
    }
}
