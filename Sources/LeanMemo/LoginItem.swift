// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import LeanMemoUI
import Observation
import ServiceManagement

enum LoginItemStatus: Equatable {
    case enabled, notRegistered, requiresApproval, notFound
}

@MainActor
protocol LoginItem {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

struct SystemLoginItem: LoginItem {
    private var service: SMAppService { .mainApp }

    var status: LoginItemStatus {
        switch service.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        case .notRegistered: .notRegistered
        @unknown default: .notFound
        }
    }

    func register() throws { try service.register() }
    func unregister() throws { try service.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

extension OpenAtLoginState {
    /// What the toggle shows for a status; `failed` is true when the last change threw.
    init(status: LoginItemStatus, failed: Bool) {
        if failed || status == .notFound {
            self.init(isOn: false, needsApproval: false, failed: true)
            return
        }
        switch status {
        case .enabled: self.init(isOn: true)
        case .requiresApproval: self.init(isOn: true, needsApproval: true)
        case .notRegistered, .notFound: self.init(isOn: false)
        }
    }
}

/// The open-at-login toggle: it always shows the real status, read when the pane appears and after each change.
@MainActor @Observable
final class OpenAtLogin {
    private(set) var state = OpenAtLoginState(isOn: false)
    @ObservationIgnored private let item: any LoginItem

    init(item: any LoginItem) {
        self.item = item
    }

    func refresh() {
        state = OpenAtLoginState(status: item.status, failed: false)
    }

    func set(_ isOn: Bool) {
        var failed = false
        do {
            if isOn { try item.register() } else { try item.unregister() }
        } catch {
            AppLog.app.error("changing open at login failed: \(String(describing: error), privacy: .public)")
            failed = true
        }
        state = OpenAtLoginState(status: item.status, failed: failed)
    }

    func openSystemSettings() {
        item.openSystemSettings()
    }
}
