// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import SwiftUI

public struct MeetingAppState: Identifiable {
    public var id: String
    public var name: String
    public var icon: NSImage
    public var isEnabled: Bool

    public init(id: String, name: String, icon: NSImage, isEnabled: Bool) {
        self.id = id
        self.name = name
        self.icon = icon
        self.isEnabled = isEnabled
    }
}

public struct MeetingsPaneState {
    public var autoRecord: Bool
    public var apps: [MeetingAppState]
    public var useCalendar: PermissionSwitchState

    public init(
        autoRecord: Bool, apps: [MeetingAppState], useCalendar: PermissionSwitchState = PermissionSwitchState(isOn: false, permission: .notAsked)
    ) {
        self.autoRecord = autoRecord
        self.apps = apps
        self.useCalendar = useCalendar
    }
}

public struct MeetingsPaneActions {
    public var setAutoRecord: (Bool) -> Void
    public var setAppEnabled: (String, Bool) -> Void
    public var setUseCalendar: (Bool) -> Void
    public var openCalendarSettings: () -> Void

    public init(
        setAutoRecord: @escaping (Bool) -> Void, setAppEnabled: @escaping (String, Bool) -> Void, setUseCalendar: @escaping (Bool) -> Void,
        openCalendarSettings: @escaping () -> Void
    ) {
        self.setAutoRecord = setAutoRecord
        self.setAppEnabled = setAppEnabled
        self.setUseCalendar = setUseCalendar
        self.openCalendarSettings = openCalendarSettings
    }
}

public struct MeetingsPane: View {
    private let state: MeetingsPaneState
    private let actions: MeetingsPaneActions
    private let t = Strings()

    public init(state: MeetingsPaneState, actions: MeetingsPaneActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        SettingsForm {
            Section {
                Toggle(t("meetings.auto"), isOn: Binding(get: { state.autoRecord }, set: { actions.setAutoRecord($0) }))
            } footer: {
                Text(t("meetings.auto.detail"))
            }
            Section {
                PermissionSwitch(
                    title: t("meetings.calendar"), refusedMessage: t("meetings.calendar.refused"), state: state.useCalendar,
                    set: actions.setUseCalendar, openSettings: actions.openCalendarSettings)
            } footer: {
                Text(t("meetings.calendar.detail"))
            }
            Section {
                ForEach(state.apps) { app in
                    Toggle(isOn: Binding(get: { app.isEnabled }, set: { actions.setAppEnabled(app.id, $0) })) {
                        Label {
                            Text(app.name)
                        } icon: {
                            Image(nsImage: app.icon).resizable().frame(width: 20, height: 20)
                        }
                    }
                }
            } header: {
                Text(t("meetings.apps"))
            } footer: {
                Text(t("meetings.apps.detail"))
            }
        }
    }
}
