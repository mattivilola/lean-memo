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
    public var showWelcomeGuide: () -> Void
    public var appeared: () -> Void

    public init(
        setEnabled: @escaping (Bool) -> Void, setOpenAtLogin: @escaping (Bool) -> Void,
        setRecordingPill: @escaping (RecordingPillMode) -> Void, setAutomaticUpdates: @escaping (Bool) -> Void,
        openLoginItemsSettings: @escaping () -> Void, showWelcomeGuide: @escaping () -> Void, appeared: @escaping () -> Void
    ) {
        self.setEnabled = setEnabled
        self.setOpenAtLogin = setOpenAtLogin
        self.setRecordingPill = setRecordingPill
        self.setAutomaticUpdates = setAutomaticUpdates
        self.openLoginItemsSettings = openLoginItemsSettings
        self.showWelcomeGuide = showWelcomeGuide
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
                OpenAtLoginRows(
                    state: state.openAtLogin, setOpenAtLogin: actions.setOpenAtLogin, openLoginItemsSettings: actions.openLoginItemsSettings)
            }
            Section {
                Picker(t("general.pill"), selection: Binding(get: { state.recordingPill }, set: { actions.setRecordingPill($0) })) {
                    Text(t("general.pill.automatic")).tag(RecordingPillMode.automatic)
                    Text(t("general.pill.always")).tag(RecordingPillMode.always)
                    Text(t("general.pill.never")).tag(RecordingPillMode.never)
                }
            }
            Section {
                AutomaticUpdatesRows(state: state.updates, setAutomaticUpdates: actions.setAutomaticUpdates)
            }
            Section {
                HStack {
                    Spacer()
                    Button(t("general.welcome"), action: actions.showWelcomeGuide).secondaryButton()
                }
            }
        }
        .onAppear(perform: actions.appeared)
    }
}

/// The switch for checking for updates automatically, as rows of a form section. A build without an updater says so.
struct AutomaticUpdatesRows: View {
    let state: AutomaticUpdatesState
    let setAutomaticUpdates: (Bool) -> Void
    private let t = Strings()

    var body: some View {
        Toggle(t("general.updates"), isOn: Binding(get: { state.isOn }, set: { setAutomaticUpdates($0) }))
            .disabled(!state.isAvailable)
        if !state.isAvailable {
            Text(t("general.updates.unavailable")).foregroundStyle(.secondary)
        }
    }
}

/// The open-at-login toggle with what the system says about it, as rows of a form section.
struct OpenAtLoginRows: View {
    let state: OpenAtLoginState
    let setOpenAtLogin: (Bool) -> Void
    let openLoginItemsSettings: () -> Void
    private let t = Strings()

    var body: some View {
        Toggle(t("general.login"), isOn: Binding(get: { state.isOn }, set: { setOpenAtLogin($0) }))
        if state.needsApproval {
            HStack(alignment: .firstTextBaseline) {
                Text(t("general.login.approval"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(t("general.login.openSettings"), action: openLoginItemsSettings)
                    .secondaryButton()
            }
        }
        if state.failed {
            Text(t("general.login.failed")).foregroundStyle(.secondary)
        }
    }
}
