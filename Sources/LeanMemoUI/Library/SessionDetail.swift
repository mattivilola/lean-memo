// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

struct SessionDetail: View {
    let detail: LibraryDetail
    let state: LibraryState
    let actions: LibraryActions
    let playback: PlaybackState
    @Binding var isRenaming: Bool
    let askToDelete: (SessionSummary) -> Void
    private let t = Strings()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SessionHeader(
                session: detail.session, attendees: detail.attendees, search: detail.search, actions: actions, isRenaming: $isRenaming,
                askToDelete: askToDelete)
            player
            tabs
            content
        }
        .id(detail.session.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var player: some View {
        switch detail.player {
        case .ready, .blocked:
            PlayerBar(session: detail.session, isBlocked: detail.player == .blocked, playback: playback, actions: actions)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        case .deleted:
            Note(symbol: "speaker.slash", text: t("player.deleted"))
        case .unreadable:
            Note(symbol: "exclamationmark.triangle", text: t("player.unreadable"))
        case .recording:
            EmptyView()
        }
    }

    private var tabs: some View {
        // The picker has no label, not a hidden one: a hidden label still takes room and moves the control off the content's edge.
        Picker(selection: Binding(get: { state.detailTab }, set: { actions.setTab($0) })) {
            Text(t("detail.tab.transcript")).tag(DetailTab.transcript)
            Text(t("detail.tab.notes")).tag(DetailTab.notes)
            Text(screenshotsTabTitle).tag(DetailTab.screenshots)
        } label: {
            EmptyView()
        }
        .pickerStyle(.segmented)
        .accessibilityLabel(t("detail.tab.label"))
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) { copyControl }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    /// Copies what the tab shows, once there is something to copy.
    @ViewBuilder private var copyControl: some View {
        switch (state.detailTab, detail.transcript, detail.notes) {
        case (.transcript, .ready(let paragraphs), _) where !paragraphs.isEmpty:
            CopyControl(title: t("detail.copy.transcript"), sessionID: detail.session.id, content: .transcript, actions: actions)
        case (.notes, _, .ready):
            CopyControl(title: t("detail.copy.notes"), sessionID: detail.session.id, content: .notes, actions: actions)
        default:
            EmptyView()
        }
    }

    /// "Screenshots", or "Screenshots (2)" with how many of them the search finds, when it finds any.
    private var screenshotsTabTitle: String {
        let matches = state.query.indexedTerms.isEmpty ? 0 : detail.screenshots.matchCount
        return matches > 0 ? t("detail.tab.screenshots.matches", matches) : t("detail.tab.screenshots")
    }

    @ViewBuilder private var content: some View {
        Divider()
        switch state.detailTab {
        case .transcript: transcript
        case .notes: NotesView(session: detail.session, state: detail.notes, actions: actions)
        case .screenshots: ScreenshotsView(state: detail.screenshots, reveal: state.screenshotReveal, actions: actions)
        }
    }

    @ViewBuilder private var transcript: some View {
        switch detail.transcript {
        case .ready(let paragraphs):
            TranscriptView(paragraphs: paragraphs, search: detail.search, reveal: state.reveal, playback: playback, actions: actions)
        case .recording:
            Placeholder(symbol: "record.circle", title: t("transcript.recording"))
        case .waiting:
            Placeholder(symbol: "hourglass", title: t("transcript.waiting.title"), message: t("transcript.waiting.detail"))
        case .transcribing(let progress):
            Placeholder(symbol: "text.append", title: progress.map { t("transcript.runningProgress", Int(($0 * 100).rounded())) } ?? t("transcript.running"))
        case .failed:
            Placeholder(
                symbol: "exclamationmark.triangle", title: t("transcript.failed"), buttonTitle: t("transcript.retry"),
                button: { actions.transcribeAgain(detail.session.id) })
        case .noSpeech:
            Placeholder(symbol: "text.bubble", title: t("transcript.noSpeech"))
        case .notTranscribed:
            Placeholder(
                symbol: "text.bubble", title: t("transcript.none"), buttonTitle: detail.session.hasAudio ? t("transcript.start") : nil,
                button: { actions.transcribeAgain(detail.session.id) })
        }
    }
}

/// A split button on the tab row: a click copies formatted text, the menu copies Markdown. The label says "Copied" for two seconds.
private struct CopyControl: View {
    let title: String
    let sessionID: Int64
    let content: SessionExport.Content
    let actions: LibraryActions
    @State private var copied = false
    private let t = Strings()

    var body: some View {
        Menu {
            Button(t("detail.copy.markdown")) { copy(.markdown) }
        } label: {
            // Both labels are always laid out, so the control keeps the width of the wider one.
            ZStack {
                label(title, symbol: "doc.on.doc").opacity(copied ? 0 : 1)
                label(t("detail.copied"), symbol: "checkmark").opacity(copied ? 1 : 0)
            }
        } primaryAction: {
            copy(.formatted)
        }
        .secondaryButton()
        .controlSize(.small)
        .fixedSize()
        .help(t("detail.copy.help"))
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func label(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
    }

    private func copy(_ style: CopyStyle) {
        actions.copy(sessionID, content, style)
        copied = true
    }
}

private struct Note: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SessionHeader: View {
    let session: SessionSummary
    let attendees: [String]
    let search: TranscriptSearch?
    let actions: LibraryActions
    @Binding var isRenaming: Bool
    let askToDelete: (SessionSummary) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    private let t = Strings()

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                EditableTitle(title: session.title, isEditing: $isRenaming) { actions.rename(session.id, $0) }
                Text(details)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                if let line = AttendeeLine.text(for: attendees, locale: locale) {
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            if let search {
                MatchStepper(search: search, actions: actions)
            }
            Menu {
                SessionMenuItems(session: session, actions: actions, rename: { _ in isRenaming = true }, askToDelete: askToDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(t("action.more"))
            .help(t("action.more"))
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    private var details: String {
        let day = session.startedAt.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: locale, timeZone: timeZone))
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone)
        var parts = [day]
        if let end = session.endedAt {
            parts.append("\(session.startedAt.formatted(time))–\(end.formatted(time))")
            parts.append(SessionDuration.string(end.timeIntervalSince(session.startedAt), locale: locale))
        } else {
            parts.append(session.startedAt.formatted(time))
        }
        switch session.kind {
        case .note: parts.append(t("note.title"))
        case .meeting: if let app = session.appName { parts.append(app) }
        }
        if let place = session.place { parts.append(place) }
        if session.status == .interrupted { parts.append(t("today.interrupted")) }
        return parts.joined(separator: " · ")
    }
}

/// "3 of 12" with buttons to step to the previous and the next match of the search in the transcript.
private struct MatchStepper: View {
    let search: TranscriptSearch
    let actions: LibraryActions
    private let t = Strings()

    var body: some View {
        HStack(spacing: 4) {
            Text(t("library.match.position", search.currentIndex + 1, search.count))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel(t("library.match.accessibility", search.currentIndex + 1, search.count))
            Button(action: actions.previousMatch) {
                Image(systemName: "chevron.up")
            }
            .accessibilityLabel(t("library.match.previous"))
            .help(t("library.match.previous"))
            Button(action: actions.nextMatch) {
                Image(systemName: "chevron.down")
            }
            .accessibilityLabel(t("library.match.next"))
            .help(t("library.match.next"))
        }
        .buttonStyle(.borderless)
        .font(.callout.weight(.semibold))
        .fixedSize()
        .accessibilityElement(children: .contain)
    }
}

/// The recording's title: click to edit, Return commits, Escape cancels.
private struct EditableTitle: View {
    let title: String
    @Binding var isEditing: Bool
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool
    private let t = Strings()

    var body: some View {
        Group {
            if isEditing {
                TextField(t("row.renameField"), text: $draft)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit(finish)
                    .onExitCommand { isEditing = false }
                    .onChange(of: isFocused) { if !isFocused { finish() } }
                    .onAppear {
                        draft = title
                        isFocused = true
                    }
            } else {
                Text(title)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture { isEditing = true }
                    .help(t("library.rename.hint"))
            }
        }
        .font(.title2.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func finish() {
        guard isEditing else { return }
        isEditing = false
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != title { commit(trimmed) }
    }
}
