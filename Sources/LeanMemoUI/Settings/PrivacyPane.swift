// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

/// What the system says about a permission Lean Memo needs.
public enum PermissionStatus: Equatable, Sendable {
    case allowed, denied, notAsked
    /// macOS gives apps no way to ask; the person checks in System Settings.
    case unknown
}

public struct PrivacyPaneState: Equatable, Sendable {
    public var microphone: PermissionStatus
    public var systemAudio: PermissionStatus
    public var folderPath: String
    /// Decides which hosts are listed and what each is used for.
    public var flavor: BuildFlavor
    /// The AI server the person connected, or nil. It is the one host that is not fixed, so it is listed with the others.
    public var aiEndpoint: AIEndpoint?

    /// Every host this build may contact; empty when it makes no network connections.
    public var destinations: [NetworkDestination] { NetworkDestination.used(by: flavor) }

    public init(
        microphone: PermissionStatus, systemAudio: PermissionStatus, folderPath: String, flavor: BuildFlavor, aiEndpoint: AIEndpoint? = nil
    ) {
        self.microphone = microphone
        self.systemAudio = systemAudio
        self.folderPath = folderPath
        self.flavor = flavor
        self.aiEndpoint = aiEndpoint
    }
}

public struct PrivacyPaneActions {
    public var openMicrophoneSettings: () -> Void
    public var openSystemAudioSettings: () -> Void
    public var appeared: () -> Void

    public init(openMicrophoneSettings: @escaping () -> Void, openSystemAudioSettings: @escaping () -> Void, appeared: @escaping () -> Void) {
        self.openMicrophoneSettings = openMicrophoneSettings
        self.openSystemAudioSettings = openSystemAudioSettings
        self.appeared = appeared
    }
}

public struct PrivacyPane: View {
    private let state: PrivacyPaneState
    private let actions: PrivacyPaneActions
    private let t = Strings()

    public init(state: PrivacyPaneState, actions: PrivacyPaneActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        SettingsForm {
            Section(t("privacy.permissions")) {
                permissionRow(t("privacy.microphone"), state.microphone, open: actions.openMicrophoneSettings)
                permissionRow(t("privacy.systemAudio"), state.systemAudio, open: actions.openSystemAudioSettings)
            }
            Section {
                LabeledContent(t("recording.folder")) {
                    Text(state.folderPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .help(state.folderPath)
                }
            } header: {
                Text(t("privacy.files"))
            } footer: {
                Text(t("recording.folder.privacy"))
            }
            Section(t("privacy.network")) {
                Text(state.destinations.isEmpty && state.aiEndpoint == nil ? t("privacy.network.none") : t("privacy.network.complete"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(state.destinations, id: \.host) { destination in
                    destinationRow(destination)
                }
                if let endpoint = state.aiEndpoint {
                    aiRow(endpoint)
                }
            }
        }
        .onAppear(perform: actions.appeared)
    }

    private func permissionRow(_ title: String, _ status: PermissionStatus, open: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(statusText(status)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(t("attention.privacy.action"), action: open).secondaryButton()
        }
    }

    private func statusText(_ status: PermissionStatus) -> String {
        switch status {
        case .allowed: t("privacy.permission.allowed")
        case .denied: t("privacy.permission.denied")
        case .notAsked: t("privacy.permission.notAsked")
        case .unknown: t("privacy.permission.unknown")
        }
    }

    private func destinationRow(_ destination: NetworkDestination) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(destination.host).font(.body.weight(.medium)).textSelection(.enabled)
            ForEach(destination.uses(in: state.flavor), id: \.self) { use in
                VStack(alignment: .leading, spacing: 4) {
                    Text(t(use.purposeKey)).foregroundStyle(.secondary)
                    detail(t("privacy.network.when"), t(use.triggerKey))
                    detail(t("privacy.network.sent"), t(use.sentKey))
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func aiRow(_ endpoint: AIEndpoint) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(endpoint.host).font(.body.weight(.medium)).textSelection(.enabled)
            VStack(alignment: .leading, spacing: 4) {
                Text(t("network.ai.purpose")).foregroundStyle(.secondary)
                detail(t("privacy.network.when"), t("network.ai.trigger"))
                detail(t("privacy.network.sent"), endpoint.isLocal ? t("network.ai.sentLocal") : t("network.ai.sent"))
            }
        }
        .padding(.vertical, 2)
    }

    private func detail(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 76, alignment: .leading)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
