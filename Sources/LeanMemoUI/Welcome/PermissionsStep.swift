// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// The three permissions, each with where it stands and the one button that moves it on.
struct PermissionsStep: View {
    let state: WelcomePermissionsState
    let actions: WelcomePermissionsActions
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .top) {
            WelcomeForm {
                Section {
                    PermissionRow(
                        title: t("privacy.microphone"), qualifier: t("welcome.permissions.required"),
                        detail: t("welcome.permissions.microphone.detail"), status: microphoneStatus, button: microphoneButton)
                    PermissionRow(
                        title: t("privacy.systemAudio"), qualifier: t("welcome.permissions.required"),
                        detail: t("welcome.permissions.systemAudio.detail"), status: systemAudioStatus, button: systemAudioButton)
                    PermissionRow(
                        title: t("welcome.permissions.screen"), qualifier: t("welcome.permissions.optional"),
                        detail: t("welcome.permissions.screen.detail"), status: screenStatus, button: screenButton)
                }
            }
            .padding(.top, 8)
        }
    }

    // MARK: Microphone

    private var microphoneStatus: PermissionRow.Status {
        switch state.microphone {
        case .allowed: .allowed(t("privacy.permission.allowed"))
        case .denied: .blocked(t("privacy.permission.denied"))
        case .notAsked, .unknown: .waiting(t("privacy.permission.notAsked"))
        }
    }

    private var microphoneButton: PermissionRow.Button? {
        switch state.microphone {
        case .allowed: nil
        case .denied: .init(title: t("welcome.permissions.openSettings"), action: actions.openMicrophoneSettings)
        case .notAsked, .unknown: .init(title: t("welcome.permissions.allow"), action: actions.allowMicrophone)
        }
    }

    // MARK: System audio

    private var systemAudioStatus: PermissionRow.Status {
        switch state.systemAudio {
        case .notAsked: .waiting(t("privacy.permission.notAsked"))
        case .asking: .working(t("welcome.permissions.systemAudio.asking"))
        case .asked: .waiting(t("welcome.permissions.systemAudio.asked"))
        case .unavailable: .waiting(t("welcome.permissions.systemAudio.later"))
        }
    }

    private var systemAudioButton: PermissionRow.Button? {
        switch state.systemAudio {
        case .notAsked:
            .init(title: t("welcome.permissions.allow"), isEnabled: state.microphone != .denied, action: actions.allowSystemAudio)
        case .asking: nil
        case .asked, .unavailable: .init(title: t("welcome.permissions.openSettings"), action: actions.openSystemAudioSettings)
        }
    }

    // MARK: Screen recording

    private var screenStatus: PermissionRow.Status {
        state.screenRecording == .allowed ? .allowed(t("privacy.permission.allowed")) : .waiting(t("privacy.permission.denied"))
    }

    private var screenButton: PermissionRow.Button? {
        state.screenRecording == .allowed ? nil : .init(title: t("welcome.permissions.allow"), action: actions.allowScreenRecording)
    }
}

private struct PermissionRow: View {
    enum Status {
        case allowed(String)
        case waiting(String)
        case blocked(String)
        case working(String)
    }

    struct Button {
        var title: String
        var isEnabled = true
        var action: () -> Void
    }

    let title: String
    let qualifier: String
    let detail: String
    let status: Status
    let button: Button?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).font(.body.weight(.medium))
                    Text(qualifier).font(.caption).foregroundStyle(.secondary)
                }
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                statusLine.padding(.top, 2)
            }
            Spacer(minLength: 8)
            if let button {
                SwiftUI.Button(button.title, action: button.action)
                    .secondaryButton()
                    .disabled(!button.isEnabled)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var statusLine: some View {
        switch status {
        case .allowed(let text):
            Label { Text(text) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green) }
                .font(.callout)
        case .waiting(let text):
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .blocked(let text):
            Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention) }
                .font(.callout)
        case .working(let text):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(text).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
