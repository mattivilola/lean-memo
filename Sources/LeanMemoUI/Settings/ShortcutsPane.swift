// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public enum ShortcutRejection: Equatable, Sendable {
    case needsModifier
    case conflict(HotkeyAction)
    case unavailable
}

public struct ShortcutsPaneState: Equatable, Sendable {
    public var bindings: [HotkeyAction: Hotkey]
    /// Bindings the system refused to register, for example at launch.
    public var unavailable: Set<HotkeyAction>

    public init(bindings: [HotkeyAction: Hotkey], unavailable: Set<HotkeyAction> = []) {
        self.bindings = bindings
        self.unavailable = unavailable
    }

    var canRestoreDefaults: Bool { bindings != Hotkey.defaults }
}

public struct ShortcutsPaneActions {
    /// Returns why the shortcut was refused, or nil once it is saved.
    public var setHotkey: (HotkeyAction, Hotkey) -> ShortcutRejection?
    public var setRecording: (Bool) -> Void
    public var restoreDefaults: () -> Void

    public init(
        setHotkey: @escaping (HotkeyAction, Hotkey) -> ShortcutRejection?, setRecording: @escaping (Bool) -> Void,
        restoreDefaults: @escaping () -> Void
    ) {
        self.setHotkey = setHotkey
        self.setRecording = setRecording
        self.restoreDefaults = restoreDefaults
    }
}

extension HotkeyAction {
    var titleKey: String {
        switch self {
        case .toggleNote: "shortcuts.toggleNote"
        case .pause: "shortcuts.pause"
        case .muteMic: "shortcuts.mute"
        case .screenshot: "shortcuts.screenshot"
        }
    }
}

public struct ShortcutsPane: View {
    private let state: ShortcutsPaneState
    private let actions: ShortcutsPaneActions
    @State private var rejections: [HotkeyAction: ShortcutRejection] = [:]
    private let t = Strings()

    public init(state: ShortcutsPaneState, actions: ShortcutsPaneActions) {
        self.state = state
        self.actions = actions
    }

    init(state: ShortcutsPaneState, actions: ShortcutsPaneActions, rejections: [HotkeyAction: ShortcutRejection]) {
        self.init(state: state, actions: actions)
        _rejections = State(initialValue: rejections)
    }

    public var body: some View {
        SettingsForm {
            Section {
                ForEach(HotkeyAction.allCases, id: \.self, content: row)
            } footer: {
                Text(t("shortcuts.detail"))
            }
            Section {
                HStack {
                    Spacer()
                    Button(t("shortcuts.restore")) {
                        rejections = [:]
                        actions.restoreDefaults()
                    }
                    .secondaryButton()
                    .disabled(!state.canRestoreDefaults)
                }
            }
        }
    }

    private func row(_ action: HotkeyAction) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(t(action.titleKey)) {
                HotkeyRecorder(
                    hotkey: state.bindings[action], recordingTitle: t("shortcuts.recording"), releaseTitle: t("shortcuts.release"),
                    reject: { hotkey in
                        let rejection = actions.setHotkey(action, hotkey)
                        rejections[action] = rejection
                        return rejection != nil
                    },
                    onRecordingChanged: actions.setRecording)
                    .frame(width: 130, height: 22)
            }
            if let rejection = rejections[action] ?? (state.unavailable.contains(action) ? .unavailable : nil) {
                Text(message(for: rejection))
                    .font(.caption)
                    .foregroundStyle(BrandColor.recording)
            }
        }
    }

    private func message(for rejection: ShortcutRejection) -> String {
        switch rejection {
        case .needsModifier: t("shortcuts.needsModifier")
        case .conflict(let other): t("shortcuts.conflict", t(other.titleKey))
        case .unavailable: t("shortcuts.unavailable")
        }
    }
}
