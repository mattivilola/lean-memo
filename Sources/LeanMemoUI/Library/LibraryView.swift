// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

/// The Library window's content: the list of recordings and the selected recording with its player and transcript.
public struct LibraryView: View {
    public static let minimumSize = CGSize(width: 760, height: 480)
    public static let defaultSize = CGSize(width: 1040, height: 680)

    private let state: LibraryState
    private let actions: LibraryActions
    private let playback: PlaybackState
    @State private var isRenaming = false
    @State private var pendingDelete: SessionSummary?
    private let t = Strings()

    public init(state: LibraryState, actions: LibraryActions, playback: PlaybackState) {
        self.state = state
        self.actions = actions
        self.playback = playback
    }

    public var body: some View {
        Group {
            if state.hasSessions {
                NavigationSplitView {
                    SessionList(state: state, actions: actions, rename: beginRename, askToDelete: { pendingDelete = $0 })
                        .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 400)
                } detail: {
                    if state.isAskShown {
                        AskView(ask: state.ask, actions: actions)
                    } else if let detail = state.detail {
                        SessionDetail(
                            detail: detail, state: state, actions: actions, playback: playback, isRenaming: $isRenaming,
                            askToDelete: { pendingDelete = $0 })
                    } else {
                        Placeholder(symbol: "waveform", title: t("library.select"))
                    }
                }
                .toolbar {
                    ToolbarItem {
                        Toggle(isOn: Binding(get: { state.isAskShown }, set: { actions.setAskShown($0) })) {
                            Label(t("ask.title"), systemImage: "sparkles")
                        }
                        .help(t("ask.help"))
                    }
                }
            } else {
                EmptyLibrary()
            }
        }
        .tint(BrandColor.accent)
        .confirmationDialog(
            pendingDelete.map { t("library.delete.title", $0.title) } ?? "", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible, presenting: pendingDelete
        ) { session in
            Button(t("row.deleteConfirm"), role: .destructive) { actions.delete(session.id) }
            Button(t("action.cancel"), role: .cancel) {}
        } message: { _ in
            Text(t("library.delete.message"))
        }
    }

    private func beginRename(_ id: Int64) {
        if state.selectedID != id { actions.select(id) }
        isRenaming = true
    }
}

/// A centred symbol and line of text, for a column with nothing to show yet.
struct Placeholder: View {
    let symbol: String
    let title: String
    var message: String?
    var buttonTitle: String?
    var button: () -> Void = {}
    /// Shows a progress indicator in place of the symbol.
    var showsProgress = false

    var body: some View {
        VStack(spacing: 10) {
            if showsProgress {
                ProgressView()
                    .controlSize(.large)
                    .frame(height: 34)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title3.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let buttonTitle {
                Button(buttonTitle, action: button)
                    .secondaryButton()
                    .padding(.top, 4)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

private struct EmptyLibrary: View {
    @Environment(\.brandArtwork) private var artwork
    private let t = Strings()

    var body: some View {
        VStack(spacing: 14) {
            artwork?.appIcon
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(t("library.empty.title"))
                .font(.title2.weight(.semibold))
            Text(t("library.empty.message"))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
