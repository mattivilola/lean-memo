// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// A feature the person switches on that needs a macOS permission: whether it is on, and what macOS says about the permission.
public struct PermissionSwitchState: Equatable, Sendable {
    public var isOn: Bool
    public var permission: PermissionStatus

    public init(isOn: Bool, permission: PermissionStatus) {
        self.isOn = isOn
        self.permission = permission
    }

    /// The feature is on, but macOS has refused the permission, so it cannot work.
    var isRefused: Bool { isOn && permission == .denied }
}

/// The switch, and when macOS has refused the permission, why that matters and a button to System Settings.
struct PermissionSwitch: View {
    let title: String
    let refusedMessage: String
    let state: PermissionSwitchState
    let set: (Bool) -> Void
    let openSettings: () -> Void
    private let t = Strings()

    init(title: String, refusedMessage: String, state: PermissionSwitchState, set: @escaping (Bool) -> Void, openSettings: @escaping () -> Void) {
        self.title = title
        self.refusedMessage = refusedMessage
        self.state = state
        self.set = set
        self.openSettings = openSettings
    }

    var body: some View {
        Toggle(title, isOn: Binding(get: { state.isOn }, set: { set($0) }))
        if state.isRefused {
            Label {
                Text(refusedMessage).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
            }
            HStack {
                Spacer()
                Button(t("attention.privacy.action"), action: openSettings).secondaryButton()
            }
        }
    }
}
