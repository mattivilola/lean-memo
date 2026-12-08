// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct LicensePaneState: Equatable, Sendable {
    public enum Form: Equatable, Sendable {
        /// A build from source: no licence is needed.
        case community
        case unlicensed
        /// Activated with a Polar key.
        case key(maskedKey: String, activatedAt: Date)
        /// Activated with an offline licence file.
        case file(licenseID: String, email: String)
    }

    public enum Failure: Equatable, Sendable {
        case keyNotFound, activationRefused, offline
        case unexpected(status: Int)
        case invalidFile
        case notSaved
    }

    /// The outcome of the last action, shown under the controls.
    public enum Message: Equatable, Sendable {
        case activated
        case stillValid
        case revoked
        case failed(Failure)
    }

    public var form: Form
    /// Polar is being asked.
    public var isBusy: Bool
    public var message: Message?

    public init(form: Form, isBusy: Bool = false, message: Message? = nil) {
        self.form = form
        self.isBusy = isBusy
        self.message = message
    }
}

public struct LicensePaneActions {
    public var activate: (String) -> Void
    public var buy: () -> Void
    public var openLicenseFile: () -> Void
    public var check: () -> Void
    public var manageDevices: () -> Void
    public var buyOfficialBuild: () -> Void
    public var appeared: () -> Void

    public init(
        activate: @escaping (String) -> Void, buy: @escaping () -> Void, openLicenseFile: @escaping () -> Void,
        check: @escaping () -> Void, manageDevices: @escaping () -> Void, buyOfficialBuild: @escaping () -> Void,
        appeared: @escaping () -> Void
    ) {
        self.activate = activate
        self.buy = buy
        self.openLicenseFile = openLicenseFile
        self.check = check
        self.manageDevices = manageDevices
        self.buyOfficialBuild = buyOfficialBuild
        self.appeared = appeared
    }
}

public struct LicensePane: View {
    private let state: LicensePaneState
    private let actions: LicensePaneActions
    private let key: String

    public init(state: LicensePaneState, actions: LicensePaneActions) {
        self.init(state: state, actions: actions, key: "")
    }

    init(state: LicensePaneState, actions: LicensePaneActions, key: String) {
        self.state = state
        self.actions = actions
        self.key = key
    }

    public var body: some View {
        SettingsForm {
            LicenseSections(state: state, actions: actions, key: key)
        }
        .onAppear(perform: actions.appeared)
    }
}

/// The licence in whichever form it has: the key to enter, or what is licensed. The sections of a form.
struct LicenseSections: View {
    private let state: LicensePaneState
    private let actions: LicensePaneActions
    @State private var key: String
    private let t = Strings()

    init(state: LicensePaneState, actions: LicensePaneActions, key: String = "") {
        self.state = state
        self.actions = actions
        _key = State(initialValue: key)
    }

    var body: some View {
        switch state.form {
        case .community: communityForm
        case .unlicensed: unlicensedForm
        case let .key(maskedKey, activatedAt): keyForm(maskedKey: maskedKey, activatedAt: activatedAt)
        case let .file(licenseID, email): fileForm(licenseID: licenseID, email: email)
        }
    }

    // MARK: Forms

    private var communityForm: some View {
        Section {
            Text(t("license.community")).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(t("license.buyOfficial"), action: actions.buyOfficialBuild).secondaryButton()
            }
        }
    }

    private var canActivate: Bool {
        !state.isBusy && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var unlicensedForm: some View {
        Section {
            TextField(t("license.key"), text: $key, prompt: Text(verbatim: "LMEMO-…"))
                .autocorrectionDisabled()
                .disabled(state.isBusy)
                .onSubmit { if canActivate { actions.activate(key) } }
            HStack {
                Button(t("license.openFile"), action: actions.openLicenseFile)
                    .buttonStyle(.borderless)
                    .disabled(state.isBusy)
                Spacer()
                if state.isBusy { ProgressView().controlSize(.small) }
                Button(t("action.buy"), action: actions.buy).secondaryButton()
                Button(t("license.activate")) { actions.activate(key) }
                    .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent, size: .compact))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canActivate)
            }
            messageRow
        } footer: {
            Text(t("license.activation.detail"))
        }
    }

    private func keyForm(maskedKey: String, activatedAt: Date) -> some View {
        Section {
            licensedRow
            LabeledContent(t("license.maskedKey")) { Text(maskedKey).foregroundStyle(.secondary).textSelection(.enabled) }
            LabeledContent(t("license.activatedOn")) {
                Text(activatedAt, format: .dateTime.day().month(.wide).year()).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if state.isBusy { ProgressView().controlSize(.small) }
                Button(t("license.check"), action: actions.check).disabled(state.isBusy)
                Button(t("license.manageDevices"), action: actions.manageDevices)
            }
            .secondaryButton()
            messageRow
        } footer: {
            Text(t("license.devices.detail"))
        }
    }

    private func fileForm(licenseID: String, email: String) -> some View {
        Section {
            licensedRow
            Text(t("license.licensedTo", email)).textSelection(.enabled)
            LabeledContent(t("license.id")) { Text(licenseID).foregroundStyle(.secondary).textSelection(.enabled) }
            messageRow
        }
    }

    private var licensedRow: some View {
        Label {
            Text(t("license.licensed")).font(.headline)
        } icon: {
            Image(systemName: "checkmark.seal.fill").foregroundStyle(BrandColor.accent)
        }
    }

    // MARK: Messages

    @ViewBuilder private var messageRow: some View {
        if let message = state.message {
            Label {
                Text(text(for: message)).fixedSize(horizontal: false, vertical: true)
            } icon: {
                switch message {
                case .activated, .stillValid:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(BrandColor.accent)
                case .revoked, .failed:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                }
            }
        }
    }

    private func text(for message: LicensePaneState.Message) -> String {
        switch message {
        case .activated: t("license.notice.activated")
        case .stillValid: t("license.notice.valid")
        case .revoked: t("license.notice.revoked")
        case .failed(.keyNotFound): t("license.error.keyNotFound")
        case .failed(.activationRefused): t("license.error.activationRefused")
        case .failed(.offline): t("license.error.offline")
        case .failed(.unexpected(let status)): t("license.error.unexpected", status)
        case .failed(.invalidFile): t("license.error.invalidFile")
        case .failed(.notSaved): t("license.error.notSaved")
        }
    }
}
