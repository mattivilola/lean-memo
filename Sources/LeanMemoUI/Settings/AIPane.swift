// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct AIPaneState: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case notConnected
        /// Asking the server for its models.
        case connecting
        case connected(host: String)
        case failed(AIError)
    }

    /// What is waiting for the person's consent.
    public enum Consent: Equatable, Sendable {
        case server(host: String)
        case subscription(AIProviderKind)
    }

    /// What is known about the program a subscription goes through.
    public enum Tool: Equatable, Sendable {
        /// Looking for the program and asking it whether it is signed in.
        case checking
        case notFound
        /// `path` is as it is shown, shortened with `~`.
        case found(path: String, version: String?, signIn: ToolSignIn)
    }

    /// The way of connecting the pane shows the form for: the one that is connected, or the one the person picked.
    public var provider: AIProviderKind
    /// The address and model the connection was last saved with, or the defaults. For a subscription the model is empty when the
    /// tool's own default is used.
    public var address: String
    public var model: String
    /// Whether `provider` is the way that is connected.
    public var isConnected: Bool
    /// True when an API key is saved in the Keychain. The key itself is never shown again.
    public var hasSavedKey: Bool
    /// The model ids the server listed when the person last connected or the pane last appeared.
    public var models: [String]
    public var notesAutomatic: Bool
    public var status: Status
    /// The program of a subscription; unused for the server kind.
    public var tool: Tool
    /// What waits for the person's consent. While it is set, the consent sheet is shown.
    public var consent: Consent?

    public init(
        provider: AIProviderKind = .server, address: String = AIEndpoint.defaultAddress, model: String = AppSettings.defaultAIModel,
        isConnected: Bool = false, hasSavedKey: Bool = false, models: [String] = [], notesAutomatic: Bool = true,
        status: Status = .notConnected, tool: Tool = .checking, consent: Consent? = nil
    ) {
        self.provider = provider
        self.address = address
        self.model = model
        self.isConnected = isConnected
        self.hasSavedKey = hasSavedKey
        self.models = models
        self.notesAutomatic = notesAutomatic
        self.status = status
        self.tool = tool
        self.consent = consent
    }
}

public struct AIPaneActions {
    /// The person picked a way of connecting. Nothing is connected or disconnected by it.
    public var select: (AIProviderKind) -> Void
    /// Connects with what is in the fields: the address and the API key (empty to keep the saved one), which a subscription has none
    /// of, and the model.
    public var connect: (_ provider: AIProviderKind, _ address: String, _ apiKey: String, _ model: String) -> Void
    /// The person agreed to send text to what asked for consent.
    public var confirmConsent: () -> Void
    public var cancelConsent: () -> Void
    public var disconnect: () -> Void
    public var setNotesAutomatic: (Bool) -> Void
    /// Asks for the program of a subscription with an open panel.
    public var chooseTool: (AIProviderKind) -> Void
    /// Opens the page that says how to install the program of a subscription.
    public var installTool: (AIProviderKind) -> Void
    /// Copies a command the person runs in Terminal.
    public var copyCommand: (String) -> Void
    /// The pane was shown: the model list, or the program of a subscription and its sign-in, may be asked for again.
    public var appeared: () -> Void

    public init(
        select: @escaping (AIProviderKind) -> Void, connect: @escaping (AIProviderKind, String, String, String) -> Void,
        confirmConsent: @escaping () -> Void, cancelConsent: @escaping () -> Void, disconnect: @escaping () -> Void,
        setNotesAutomatic: @escaping (Bool) -> Void, chooseTool: @escaping (AIProviderKind) -> Void,
        installTool: @escaping (AIProviderKind) -> Void, copyCommand: @escaping (String) -> Void, appeared: @escaping () -> Void
    ) {
        self.select = select
        self.connect = connect
        self.confirmConsent = confirmConsent
        self.cancelConsent = cancelConsent
        self.disconnect = disconnect
        self.setNotesAutomatic = setNotesAutomatic
        self.chooseTool = chooseTool
        self.installTool = installTool
        self.copyCommand = copyCommand
        self.appeared = appeared
    }
}

public struct AIPane: View {
    private let state: AIPaneState
    private let actions: AIPaneActions
    @State private var address: String
    @State private var apiKey = ""
    @State private var model: String
    private let t = Strings()

    public init(state: AIPaneState, actions: AIPaneActions) {
        self.state = state
        self.actions = actions
        _address = State(initialValue: state.address)
        _model = State(initialValue: state.model)
    }

    public var body: some View {
        SettingsForm {
            Section {
                Picker(t("ai.use"), selection: Binding(get: { state.provider }, set: { actions.select($0) })) {
                    Text(t("ai.use.server")).tag(AIProviderKind.server)
                    Text(t("ai.use.codex")).tag(AIProviderKind.codex)
                    Text(t("ai.use.antigravity")).tag(AIProviderKind.antigravity)
                }
                if state.provider.isSubscription {
                    toolRows(state.provider)
                } else {
                    serverRows
                }
                statusLine
                buttons
            } header: {
                Text(t("ai.connection"))
            } footer: {
                Text(state.provider.isSubscription ? t("ai.tool.footer", state.provider.toolName, state.provider.vendor) : t("ai.footer"))
            }
            Section {
                Toggle(t("ai.notes.automatic"), isOn: Binding(get: { state.notesAutomatic }, set: { actions.setNotesAutomatic($0) }))
            } header: {
                Text(t("ai.notes"))
            } footer: {
                Text(t("ai.notes.automatic.detail"))
            }
        }
        .onAppear(perform: actions.appeared)
        .sheet(isPresented: Binding(get: { state.consent != nil }, set: { if !$0 { actions.cancelConsent() } })) {
            switch state.consent {
            case .server(let host)?: AIConsentSheet(host: host, cancel: actions.cancelConsent, confirm: actions.confirmConsent)
            case .subscription(let kind)?: AIToolConsentSheet(kind: kind, cancel: actions.cancelConsent, confirm: actions.confirmConsent)
            case nil: EmptyView()
            }
        }
        // The fields show what the way that was picked was saved with.
        .onChange(of: state.provider) {
            address = state.address
            model = state.model
            apiKey = ""
        }
        // The key is kept in the field while a connection is being made, so a failure does not make the person type it again.
        .onChange(of: state.status) {
            if case .connected = state.status { apiKey = "" }
        }
    }

    @ViewBuilder private var serverRows: some View {
        TextField(t("ai.address"), text: $address, prompt: Text(verbatim: AIEndpoint.defaultAddress).foregroundStyle(.tertiary))
            .autocorrectionDisabled()
            .disabled(isBusy)
        LabeledContent(t("ai.key")) {
            // A field's own placeholder starts at the leading edge, next to the label, whatever the alignment, so it is drawn here
            // to sit where the typed key does and where the Address is.
            ZStack(alignment: .trailing) {
                SecureField(t("ai.key"), text: $apiKey)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .accessibilityHint(keyPrompt)
                    .disabled(isBusy)
                if apiKey.isEmpty {
                    Text(keyPrompt)
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        LabeledContent(t("ai.model")) {
            HStack(spacing: 4) {
                TextField(t("ai.model"), text: $model, prompt: Text(verbatim: AppSettings.defaultAIModel).foregroundStyle(.tertiary))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .disabled(isBusy)
                modelMenu
            }
        }
    }

    /// The program, whether it is signed in, and the model to ask it for.
    @ViewBuilder private func toolRows(_ kind: AIProviderKind) -> some View {
        // A row of its own, not a `LabeledContent`, which moves a long path below its label instead of shortening it.
        HStack(spacing: 8) {
            Text(t("ai.tool"))
            Spacer(minLength: 8)
            switch state.tool {
            case .checking:
                ProgressView().controlSize(.small)
                Text(t("ai.tool.checking")).foregroundStyle(.secondary)
            case .notFound:
                Text(t("ai.tool.notFound")).foregroundStyle(.secondary)
                Button(t("ai.tool.install")) { actions.installTool(kind) }.secondaryButton().controlSize(.small)
                chooseButton(kind)
            case .found(let path, let version, _):
                Text(version.map { "\(path) · \($0)" } ?? path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(path)
                chooseButton(kind)
            }
        }
        if case .found(_, _, let signIn) = state.tool {
            LabeledContent(t("ai.tool.signIn")) {
                switch signIn {
                case .signedIn(let line):
                    Text(line ?? t("ai.tool.signedIn")).foregroundStyle(.secondary)
                case .notSignedIn:
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(t("ai.tool.notSignedIn")).foregroundStyle(.secondary)
                            Button(t("ai.tool.copyCommand")) { actions.copyCommand(kind.signInCommand) }
                                .secondaryButton()
                                .controlSize(.small)
                        }
                        // The status line below says the same once the person has tried to connect.
                        if state.status != .failed(.notSignedIn(kind)) {
                            Text(t.message(for: .notSignedIn(kind)))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        LabeledContent(t("ai.model")) {
            // Drawn here for the same reason as the API key's placeholder: to sit where the typed model does.
            ZStack(alignment: .trailing) {
                TextField(t("ai.model"), text: $model)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .accessibilityHint(t("ai.model.toolDefault"))
                    .disabled(isBusy)
                if model.isEmpty {
                    Text(t("ai.model.toolDefault"))
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func chooseButton(_ kind: AIProviderKind) -> some View {
        Button(t("ai.tool.choose")) { actions.chooseTool(kind) }.secondaryButton().controlSize(.small)
    }

    private var isBusy: Bool { state.status == .connecting }

    /// A saved key is shown as a placeholder only while the address is the one it was saved for.
    private var keyPrompt: String {
        state.hasSavedKey && address == state.address ? t("ai.key.saved") : t("ai.key.placeholder")
    }

    private var modelMenu: some View {
        Menu {
            ForEach(state.models, id: \.self) { id in
                Button(id) { model = id }
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(state.models.isEmpty || isBusy)
        .accessibilityLabel(t("ai.model.choose"))
        .help(t("ai.model.choose"))
    }

    @ViewBuilder private var statusLine: some View {
        HStack(spacing: 8) {
            switch state.status {
            case .notConnected:
                Text(t("ai.status.notConnected")).foregroundStyle(.secondary)
            case .connecting:
                ProgressView().controlSize(.small)
                Text(t("ai.status.connecting")).foregroundStyle(.secondary)
            case .connected(let host):
                Label {
                    Text(t("ai.status.connected", host))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                }
            case .failed(let error):
                Label {
                    Text(t.message(for: error)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                }
            }
        }
        .font(.callout)
    }

    /// With a connection, the button saves changes and is available only after something was changed.
    private var hasChanges: Bool {
        state.provider.isSubscription ? model != state.model : address != state.address || model != state.model || !apiKey.isEmpty
    }

    /// A server needs an address and a model; a subscription needs neither, because the tool has its own default model.
    private var canConnect: Bool {
        guard !isBusy, !state.isConnected || hasChanges else { return false }
        return state.provider.isSubscription
            || (!address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var buttons: some View {
        HStack {
            Spacer()
            if state.isConnected {
                Button(t("ai.disconnect")) {
                    apiKey = ""
                    actions.disconnect()
                }
                .secondaryButton()
                .disabled(isBusy)
            }
            Button(state.isConnected ? t("ai.save") : t("ai.connect")) {
                actions.connect(state.provider, address, apiKey, model)
            }
            .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent, size: .compact))
            .keyboardShortcut(.defaultAction)
            .disabled(!canConnect)
        }
    }
}

/// Asks once, in plain words, before text is sent to a server that is not on this Mac.
struct AIConsentSheet: View {
    let host: String
    let cancel: () -> Void
    let confirm: () -> Void
    private let t = Strings()

    var body: some View {
        ConsentSheetLayout(title: t("ai.consent.title", host), message: t("ai.consent.message", host), cancel: cancel, confirm: confirm)
    }
}

/// Asks once, in plain words, before text and screenshots are given to a subscription's program.
struct AIToolConsentSheet: View {
    let kind: AIProviderKind
    let cancel: () -> Void
    let confirm: () -> Void
    private let t = Strings()

    var body: some View {
        ConsentSheetLayout(
            title: t("ai.tool.consent.title", kind.toolName, kind.vendor),
            message: t("ai.tool.consent.message", kind.toolName, kind.vendor, kind.account), cancel: cancel, confirm: confirm)
    }
}

private struct ConsentSheetLayout: View {
    let title: String
    let message: String
    let cancel: () -> Void
    let confirm: () -> Void
    private let t = Strings()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(t("action.cancel"), action: cancel).secondaryButton()
                Button(t("ai.connect"), action: confirm)
                    .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent, size: .compact))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
