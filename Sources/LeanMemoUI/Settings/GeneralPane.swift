// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct OpenAtLoginState: Equatable, Sendable {
    public var isOn: Bool
    /// The system still waits for the person to allow Lean Memo in Login Items.
    public var needsApproval: Bool
    /// The last change did not work.
    public var failed: Bool

    public init(isOn: Bool, needsApproval: Bool = false, failed: Bool = false) {
        self.isOn = isOn
        self.needsApproval = needsApproval
        self.failed = failed
    }
}

public struct GeneralPaneState: Equatable, Sendable {
    public var isEnabled: Bool
    public var openAtLogin: OpenAtLoginState
    public var recordingPill: RecordingPillMode
    public var updates: AutomaticUpdatesState

    public init(isEnabled: Bool, openAtLogin: OpenAtLoginState, recordingPill: RecordingPillMode, updates: AutomaticUpdatesState) {
        self.isEnabled = isEnabled
        self.openAtLogin = openAtLogin
        self.recordingPill = recordingPill
        self.updates = updates
    }
}

public struct GeneralPaneActions {
    public var setEnabled: (Bool) -> Void
    public var setOpenAtLogin: (Bool) -> Void
    public var setRecordingPill: (RecordingPillMode) -> Void
    public var setAutomaticUpdates: (Bool) -> Void
    public var openLoginItemsSettings: () -> Void
    public var appeared: () -> Void

    public init(
        setEnabled: @escaping (Bool) -> Void, setOpenAtLogin: @escaping (Bool) -> Void,
        setRecordingPill: @escaping (RecordingPillMode) -> Void, setAutomaticUpdates: @escaping (Bool) -> Void,
        openLoginItemsSettings: @escaping () -> Void, appeared: @escaping () -> Void
    ) {
        self.setEnabled = setEnabled
        self.setOpenAtLogin = setOpenAtLogin
        self.setRecordingPill = setRecordingPill
        self.setAutomaticUpdates = setAutomaticUpdates
        self.openLoginItemsSettings = openLoginItemsSettings
        self.appeared = appeared
    }
}

public struct GeneralPane: View {
    private let state: GeneralPaneState
    private let actions: GeneralPaneActions
    private let t = Strings()

    public init(state: GeneralPaneState, actions: GeneralPaneActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        SettingsForm {
            Section {
                Toggle(t("general.enabled"), isOn: Binding(get: { state.isEnabled }, set: { actions.setEnabled($0) }))
                Toggle(t("general.login"), isOn: Binding(get: { state.openAtLogin.isOn }, set: { actions.setOpenAtLogin($0) }))
                if state.openAtLogin.needsApproval {
                    HStack(alignment: .firstTextBaseline) {
                        Text(t("general.login.approval"))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(t("general.login.openSettings"), action: actions.openLoginItemsSettings)
                            .secondaryButton()
                    }
                }
                if state.openAtLogin.failed {
                    Text(t("general.login.failed")).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker(t("general.pill"), selection: Binding(get: { state.recordingPill }, set: { actions.setRecordingPill($0) })) {
                    Text(t("general.pill.automatic")).tag(RecordingPillMode.automatic)
                    Text(t("general.pill.always")).tag(RecordingPillMode.always)
                    Text(t("general.pill.never")).tag(RecordingPillMode.never)
                }
            }
            Section {
                Toggle(t("general.updates"), isOn: Binding(get: { state.updates.isOn }, set: { actions.setAutomaticUpdates($0) }))
                    .disabled(!state.updates.isAvailable)
                if !state.updates.isAvailable {
                    Text(t("general.updates.unavailable")).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear(perform: actions.appeared)
    }
}
