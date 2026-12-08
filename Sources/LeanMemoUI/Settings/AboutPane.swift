// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct AboutPaneState: Equatable, Sendable {
    public var version: String
    /// Nil when it equals the version.
    public var build: String?
    public var acknowledgements: String
    /// This build has an updater. A community build does not.
    public var canCheckForUpdates: Bool

    public init(version: String, build: String?, acknowledgements: String, canCheckForUpdates: Bool) {
        self.version = version
        self.build = build
        self.acknowledgements = acknowledgements
        self.canCheckForUpdates = canCheckForUpdates
    }
}

public struct AboutPaneActions {
    public var openWebsite: () -> Void
    public var openSourceCode: () -> Void
    public var checkForUpdates: () -> Void
    public var showWhatsNew: () -> Void

    public init(
        openWebsite: @escaping () -> Void, openSourceCode: @escaping () -> Void, checkForUpdates: @escaping () -> Void,
        showWhatsNew: @escaping () -> Void
    ) {
        self.openWebsite = openWebsite
        self.openSourceCode = openSourceCode
        self.checkForUpdates = checkForUpdates
        self.showWhatsNew = showWhatsNew
    }
}

public struct AboutPane: View {
    private let state: AboutPaneState
    private let actions: AboutPaneActions
    @State private var showsAcknowledgements: Bool
    @Environment(\.brandArtwork) private var artwork
    private let t = Strings()

    public init(state: AboutPaneState, actions: AboutPaneActions) {
        self.init(state: state, actions: actions, showsAcknowledgements: false)
    }

    init(state: AboutPaneState, actions: AboutPaneActions, showsAcknowledgements: Bool) {
        self.state = state
        self.actions = actions
        _showsAcknowledgements = State(initialValue: showsAcknowledgements)
    }

    public var body: some View {
        VStack(spacing: 0) {
            artwork?.appIcon
                .resizable()
                .scaledToFit()
                .frame(width: 128, height: 128)
                .accessibilityHidden(true)
            Text(AppIdentity.displayName)
                .font(.title.weight(.semibold))
                .padding(.top, 8)
            Text(versionText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            HStack(spacing: 8) {
                Button(t("menu.checkForUpdates"), action: actions.checkForUpdates)
                    .disabled(!state.canCheckForUpdates)
                Button(t("about.whatsNew"), action: actions.showWhatsNew)
            }
            .secondaryButton()
            .controlSize(.small)
            .padding(.top, 8)
            Text(t("about.description"))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .padding(.horizontal, 40)
            VStack(spacing: 2) {
                Text(t("about.created", "Matti Vilola"))
                Text(t("about.distributed", "ILO Applications S.L."))
            }
            .multilineTextAlignment(.center)
            .padding(.top, 14)
            VStack(spacing: 2) {
                Text(t("about.copyright"))
                Text(t("about.license"))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.top, 14)
            HStack(spacing: 8) {
                Button(t("about.website"), action: actions.openWebsite)
                Button(t("about.source"), action: actions.openSourceCode)
                Button(t("about.acknowledgements")) { showsAcknowledgements = true }
            }
            .secondaryButton()
            .padding(.top, 18)
        }
        .padding(.vertical, 28)
        .frame(width: SettingsLayout.paneWidth)
        .tint(BrandColor.accent)
        .sheet(isPresented: $showsAcknowledgements) {
            AcknowledgementsSheet(text: state.acknowledgements)
        }
    }

    private var versionText: String {
        guard let build = state.build else { return t("about.version", state.version) }
        return t("about.versionBuild", state.version, build)
    }
}

private struct AcknowledgementsSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    private let t = Strings()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            Divider()
            HStack {
                Spacer()
                Button(t("action.done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 440, height: 360)
    }
}
