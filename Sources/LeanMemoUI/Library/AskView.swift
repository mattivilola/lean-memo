// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

/// The detail column while Ask is shown: one question about one meeting or all meetings, and its answer.
struct AskView: View {
    private enum Scope { case meeting, all }

    let ask: AskState
    let actions: LibraryActions
    @State private var question: String
    @State private var scope: Scope
    @FocusState private var isFocused: Bool
    private let t = Strings()

    init(ask: AskState, actions: LibraryActions) {
        self.ask = ask
        self.actions = actions
        _question = State(initialValue: ask.question)
        _scope = State(initialValue: ask.scope == .allMeetings ? .all : .meeting)
    }

    var body: some View {
        if ask.isConnected {
            VStack(alignment: .leading, spacing: 0) {
                controls
                Divider()
                result
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            Placeholder(
                symbol: "sparkles", title: t("ask.notConnected.title"), message: t("ask.notConnected.message"),
                buttonTitle: t("ai.openSettings"), button: actions.showAISettings)
        }
    }

    /// A question about the selected meeting is possible only when there is one to ask about.
    private var effectiveScope: Scope { ask.meeting == nil ? .all : scope }

    private var isAsking: Bool { ask.phase == .asking }

    private var canAsk: Bool { !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isAsking }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The picker has no label, not a hidden one: a hidden label still takes room and moves the control off the content's edge.
            Picker(selection: Binding(get: { effectiveScope }, set: { scope = $0 })) {
                Text(t("ask.scope.meeting")).tag(Scope.meeting)
                Text(t("ask.scope.all")).tag(Scope.all)
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .disabled(ask.meeting == nil)
            .accessibilityLabel(t("ask.scope"))
            .fixedSize()
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField(t("ask.placeholder"), text: $question)
                        .textFieldStyle(.plain)
                        .focused($isFocused)
                        .onSubmit(send)
                        .accessibilityLabel(t("ask.field"))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                if isAsking {
                    Button(t("action.cancel"), action: actions.cancelAsk).secondaryButton()
                } else {
                    Button(t("ask.submit"), action: send)
                        .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent, size: .compact))
                        .disabled(!canAsk)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .onAppear { isFocused = true }
        .onChange(of: ask.focusRequest) { isFocused = true }
    }

    private func send() {
        guard canAsk else { return }
        let scope: AskScope
        if effectiveScope == .meeting, let meeting = ask.meeting { scope = .meeting(meeting.id) } else { scope = .allMeetings }
        actions.ask(question.trimmingCharacters(in: .whitespacesAndNewlines), scope)
    }

    @ViewBuilder private var result: some View {
        switch ask.phase {
        case .empty:
            VStack(spacing: 10) {
                Placeholder(symbol: "sparkles", title: t("ask.empty.title"), message: t("ask.empty.message"))
                    .frame(maxHeight: 220)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("ask.empty.examples")).font(.callout.weight(.medium))
                    Text("“\(t("ask.example.pricing"))”")
                    Text("“\(t("ask.example.actions"))”")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        case .asking:
            Placeholder(symbol: "sparkles", title: t("ask.asking"), showsProgress: true)
        case .nothingFound:
            Placeholder(symbol: "magnifyingglass", title: t("ask.nothingFound.title"), message: t("ask.nothingFound.message"))
        case .failed(let error):
            Placeholder(symbol: "exclamationmark.triangle", title: t("ask.failed.title"), message: t.message(for: error))
        case .answered(let statements, let source):
            Answer(statements: statements, source: source, actions: actions)
        }
    }
}

private struct Answer: View {
    let statements: [AskStatement]
    let source: AISource
    let actions: LibraryActions
    private let t = Strings()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(statements.enumerated()), id: \.offset) { _, statement in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(statement.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if !statement.citations.isEmpty {
                            FlowLayout {
                                ForEach(statement.citations, id: \.self) { citation in
                                    CitationChip(citation: citation, open: { actions.openCitation(citation) })
                                }
                            }
                        }
                    }
                }
                Text(provenance)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.top, 4)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var provenance: String {
        var parts = [t("ai.generated", source.model)]
        if !source.isLocal { parts.append(t("ai.sentTo", source.host)) }
        return parts.joined(separator: " · ")
    }
}

private struct CitationChip: View {
    let citation: AskCitation
    let open: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    private let t = Strings()

    var body: some View {
        let time = ClockTime.string(milliseconds: citation.startMs)
        let date = citation.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone))
        SourceChip(
            title: "\(citation.title) · \(date) · \(time)", symbol: citation.screenshotID == nil ? nil : "camera",
            accessibilityLabel: t(
                citation.screenshotID == nil ? "ask.citation.accessibility" : "ask.citation.screenshot.accessibility", citation.title, time),
            action: open)
    }
}
