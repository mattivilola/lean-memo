// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

/// The Notes tab of a meeting: what the AI wrote, or why there are no notes.
struct NotesView: View {
    let session: SessionSummary
    let state: NotesState
    let actions: LibraryActions
    private let t = Strings()

    var body: some View {
        switch state {
        case .notConnected:
            Placeholder(
                symbol: "sparkles", title: t("notes.notConnected.title"), message: t("notes.notConnected.message"),
                buttonTitle: t("ai.openSettings"), button: actions.showAISettings)
        case .excluded:
            Placeholder(
                symbol: "eye.slash", title: t("notes.excluded.title"), message: t("notes.excluded.message"), buttonTitle: t("ai.allow"),
                button: { actions.setAIExcluded(session.id, false) })
        case .noTranscript:
            Placeholder(symbol: "hourglass", title: t("notes.noTranscript"))
        case .none:
            Placeholder(
                symbol: "sparkles", title: t("notes.none.title"), buttonTitle: t("notes.write"), button: { actions.writeNotes(session.id) })
        case .writing:
            Placeholder(symbol: "sparkles", title: t("notes.writing"), showsProgress: true)
        case .failed(let error):
            Placeholder(
                symbol: "exclamationmark.triangle", title: t("notes.failed.title"), message: t.message(for: error),
                buttonTitle: error == .tooLong ? nil : t("notes.retry"), button: { actions.writeNotes(session.id) })
        case .ready(let notes, let rewrite):
            ReadyNotes(session: session, notes: notes, rewrite: rewrite, actions: actions)
        }
    }
}

private struct ReadyNotes: View {
    let session: SessionSummary
    let notes: SessionNotes
    let rewrite: NotesState.Rewrite
    let actions: LibraryActions
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    private let t = Strings()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !notes.content.summary.isEmpty {
                    section(t("notes.summary")) {
                        Text(notes.content.summary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                points(t("notes.decisions"), notes.content.decisions.map { Item(text: $0.text, detail: nil, startMs: $0.startMs) })
                points(
                    t("notes.actionItems"),
                    notes.content.actionItems.map { Item(text: $0.text, detail: $0.owner.map { t("notes.owner", $0) }, startMs: $0.startMs) })
                points(t("notes.openQuestions"), notes.content.openQuestions.map { Item(text: $0.text, detail: nil, startMs: $0.startMs) })
                footer
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct Item {
        var text: String
        var detail: String?
        var startMs: Int?
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    @ViewBuilder private func points(_ title: String, _ items: [Item]) -> some View {
        if !items.isEmpty {
            section(title) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.text)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let detail = item.detail {
                                    Text(detail).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            if let startMs = item.startMs {
                                let time = ClockTime.string(milliseconds: startMs)
                                SourceChip(title: time, accessibilityLabel: t("notes.playFrom", time)) {
                                    actions.setTab(.transcript)
                                    actions.playFrom(TimeInterval(startMs) / 1000)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .failed(let error) = rewrite {
                Label {
                    Text(t.message(for: error)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                }
                .font(.callout)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(provenance)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                switch rewrite {
                case .available, .failed:
                    Button(t("notes.writeAgain")) { actions.writeNotes(session.id) }.secondaryButton()
                case .writing:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(t("notes.writing")).font(.callout).foregroundStyle(.secondary)
                    }
                case .unavailable:
                    EmptyView()
                }
            }
        }
        .padding(.top, 4)
    }

    /// "AI-generated by gpt-6-luna · 9 Dec 2026", and where the text was sent unless that was this Mac.
    private var provenance: String {
        let date = notes.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone))
        var parts = [t("ai.generated", notes.model), date]
        if !notes.isLocal { parts.append(t("ai.sentTo", notes.endpointHost)) }
        return parts.joined(separator: " · ")
    }
}
