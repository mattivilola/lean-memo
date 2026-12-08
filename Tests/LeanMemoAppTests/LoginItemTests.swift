// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
private final class FakeLoginItem: LoginItem {
    struct Failure: Error {}

    var status: LoginItemStatus = .notRegistered
    var statusAfterRegister: LoginItemStatus = .enabled
    var failsToChange = false
    private(set) var settingsOpened = false

    func register() throws {
        if failsToChange { throw Failure() }
        status = statusAfterRegister
    }

    func unregister() throws {
        if failsToChange { throw Failure() }
        status = .notRegistered
    }

    func openSystemSettings() { settingsOpened = true }
}

@MainActor
@Suite struct LoginItemTests {
    @Test func statusMapsToTheViewState() {
        #expect(OpenAtLoginState(status: .enabled, failed: false) == OpenAtLoginState(isOn: true))
        #expect(OpenAtLoginState(status: .notRegistered, failed: false) == OpenAtLoginState(isOn: false))
        #expect(OpenAtLoginState(status: .requiresApproval, failed: false) == OpenAtLoginState(isOn: true, needsApproval: true))
        #expect(OpenAtLoginState(status: .notFound, failed: false) == OpenAtLoginState(isOn: false, failed: true))
    }

    @Test func anErrorTurnsTheToggleOffWithAMessage() {
        #expect(OpenAtLoginState(status: .enabled, failed: true) == OpenAtLoginState(isOn: false, failed: true))
    }

    @Test func refreshShowsTheRealStatus() {
        let item = FakeLoginItem()
        let login = OpenAtLogin(item: item)
        login.refresh()
        #expect(login.state == OpenAtLoginState(isOn: false))
        item.status = .enabled
        login.refresh()
        #expect(login.state == OpenAtLoginState(isOn: true))
    }

    @Test func turningOnAndOff() {
        let item = FakeLoginItem()
        let login = OpenAtLogin(item: item)
        login.set(true)
        #expect(login.state == OpenAtLoginState(isOn: true))
        login.set(false)
        #expect(login.state == OpenAtLoginState(isOn: false))
    }

    @Test func approvalIsShownWhenTheSystemWaitsForIt() {
        let item = FakeLoginItem()
        item.statusAfterRegister = .requiresApproval
        let login = OpenAtLogin(item: item)
        login.set(true)
        #expect(login.state == OpenAtLoginState(isOn: true, needsApproval: true))
        login.openSystemSettings()
        #expect(item.settingsOpened)
    }

    @Test func aThrownErrorLeavesTheToggleOffWithAMessage() {
        let item = FakeLoginItem()
        item.failsToChange = true
        let login = OpenAtLogin(item: item)
        login.set(true)
        #expect(login.state == OpenAtLoginState(isOn: false, failed: true))
    }
}
