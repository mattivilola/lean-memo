// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

/// The actions every recording offers, in the context menu, the swipe actions and the detail header's menu.
struct SessionMenuItems: View {
    let session: SessionSummary
    let actions: LibraryActions
    let rename: (Int64) -> Void
    let askToDelete: (SessionSummary) -> Void
    private let t = Strings()

    var body: some View {
        Button(t("row.rename"), systemImage: "pencil") { rename(session.id) }
        Button(t("row.showInFinder"), systemImage: "folder") { actions.showInFinder(session.id) }
        Button(session.aiExcluded ? t("ai.allow") : t("ai.keep"), systemImage: session.aiExcluded ? "sparkles" : "eye.slash") {
            actions.setAIExcluded(session.id, !session.aiExcluded)
        }
        if session.status != .recording {
            Button(t("library.export"), systemImage: "square.and.arrow.up") { actions.export(session.id, .markdown) }
            Button(t("library.exportText"), systemImage: "doc.plaintext") { actions.export(session.id, .plainText) }
            Button(t("library.transcribeAgain"), systemImage: "arrow.clockwise") { actions.transcribeAgain(session.id) }
                .disabled(!session.hasAudio)
            Divider()
            Button(t("row.delete"), systemImage: "trash", role: .destructive) { askToDelete(session) }
        }
    }
}

struct SessionList: View {
    let state: LibraryState
    let actions: LibraryActions
    let rename: (Int64) -> Void
    let askToDelete: (SessionSummary) -> Void
    @FocusState private var filterIsFocused: Bool
    private let t = Strings()

    var body: some View {
        VStack(spacing: 0) {
            FilterField(text: Binding(get: { state.filter }, set: { actions.setFilter($0) }), isFocused: $filterIsFocused)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            if state.sections.isEmpty {
                Placeholder(symbol: "magnifyingglass", title: t("library.noMatches", state.filter.trimmingCharacters(in: .whitespacesAndNewlines)))
            } else {
                list
            }
        }
        .onChange(of: state.filterFocusRequest) { filterIsFocused = true }
    }

    private var list: some View {
        List(selection: Binding(get: { state.selectedID }, set: { actions.select($0) })) {
            ForEach(state.sections) { section in
                Section {
                    ForEach(section.rows) { row in
                        SessionRow(
                            row: row, match: state.matches[row.id], screenshotMatch: state.screenshotMatches[row.id],
                            terms: state.query.indexedTerms, isSelected: row.id == state.selectedID)
                            .tag(row.id)
                            .listRowSeparator(.hidden)
                            .contextMenu { SessionMenuItems(session: row, actions: actions, rename: rename, askToDelete: askToDelete) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if row.status != .recording {
                                    Button(t("row.delete"), systemImage: "trash", role: .destructive) { askToDelete(row) }
                                }
                                Button(t("row.rename"), systemImage: "pencil") { rename(row.id) }
                                    .tint(.gray)
                            }
                    }
                } header: {
                    DayHeader(day: section.id, now: state.now, calendar: state.calendar)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onDeleteCommand {
            if let id = state.selectedID, let row = state.sections.lazy.flatMap(\.rows).first(where: { $0.id == id }), row.status != .recording {
                askToDelete(row)
            }
        }
    }
}

private struct FilterField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    private let t = Strings()

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(t("library.search"), text: $text)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .onExitCommand { text = "" }
                .accessibilityLabel(t("library.search.accessibility"))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("library.search.clear"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct DayHeader: View {
    let day: Date
    let now: Date
    let calendar: Calendar
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    private let t = Strings()

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private var title: String {
        if calendar.isDate(day, inSameDayAs: now) { return t("today.title") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return t("library.yesterday")
        }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        let format = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone).weekday(.wide).day().month(.wide)
        return (sameYear ? format : format.year()).format(day)
    }
}

private struct SessionRow: View {
    let row: SessionSummary
    /// What the transcript search found in the session, with the terms it looked for, or nil.
    let match: TranscriptMatch?
    /// What the screenshot search found in the session; shown when the transcript has no match.
    let screenshotMatch: ScreenshotMatch?
    let terms: [String]
    let isSelected: Bool
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    private let t = Strings()

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let match {
                    snippet(text: match.firstText, count: match.count, inScreenshot: false)
                } else if let screenshotMatch {
                    snippet(text: screenshotMatch.text, count: screenshotMatch.count, inScreenshot: true)
                }
            }
            Spacer(minLength: 4)
            glyph
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue(stateDescription ?? "")
    }

    /// The matching passage, with the terms in the primary colour and semibold, and how many passages matched when there are several.
    /// A passage of a screenshot has a camera symbol before it.
    private func snippet(text: String, count: Int, inScreenshot: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if inScreenshot {
                Image(systemName: "camera")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(t("library.match.inScreenshot"))
            }
            SearchSnippetText.make(SearchSnippet.make(text: text, terms: terms))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if count > 1 {
                Text(count.formatted(.number.locale(locale)))
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .accessibilityLabel(t.plural("library.matches", count: count))
            }
        }
    }

    private var subtitle: String {
        let time = row.startedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
        var parts = [time]
        if let duration = row.duration { parts.append(SessionDuration.string(duration, locale: locale)) }
        switch row.kind {
        case .note: parts.append(t("note.title"))
        case .meeting: if let app = row.appName { parts.append(app) }
        }
        return parts.joined(separator: " · ")
    }

    /// A selected row in an active window is drawn on the accent colour, so its glyphs turn white.
    private var isEmphasized: Bool { isSelected && activeState != .inactive }

    private enum Glyph { case recording, failed, interrupted, transcribing, noAudio }

    /// The one thing most worth saying about the row, if there is anything.
    private var glyphKind: Glyph? {
        if row.status == .recording { return .recording }
        if row.transcriptStatus == .failed { return .failed }
        if row.status == .interrupted { return .interrupted }
        if row.transcriptStatus == .running { return .transcribing }
        if !row.hasAudio { return .noAudio }
        return nil
    }

    private var stateDescription: String? {
        switch glyphKind {
        case .recording: t("today.recording")
        case .failed: t("transcript.failed")
        case .interrupted: t("today.interrupted")
        case .transcribing: t("transcript.running")
        case .noAudio: t("library.noAudio")
        case nil: nil
        }
    }

    @ViewBuilder private var glyph: some View {
        switch glyphKind {
        case .recording:
            RecordingBadge(diameter: 8, color: BrandColor.recording, ring: isEmphasized ? .white.opacity(0.9) : .clear)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(isEmphasized ? AnyShapeStyle(.white) : AnyShapeStyle(BrandColor.attention)).help(stateDescription ?? "")
        case .interrupted:
            Image(systemName: "exclamationmark.circle").foregroundStyle(isEmphasized ? AnyShapeStyle(.white) : AnyShapeStyle(BrandColor.paused)).help(stateDescription ?? "")
        case .transcribing:
            ProgressView().controlSize(.small).help(stateDescription ?? "")
        case .noAudio:
            Image(systemName: "speaker.slash").foregroundStyle(.tertiary).help(stateDescription ?? "")
        case nil:
            EmptyView()
        }
    }
}
