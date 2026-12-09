// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoAI
import LeanMemoCore
import LeanMemoUI
import Observation

/// The connection to the AI the person chose: connecting and disconnecting, and the AI that notes and Ask use. It is one of three
/// ways: an OpenAI-compatible server, or a ChatGPT or Google subscription through the vendor's own program on this Mac.
///
/// Nothing is connected until the person connects, and one way is connected at a time. Connecting a server that is not on this Mac,
/// or a subscription, first waits for their consent, and the settings are written only once the connection has been checked, so a
/// failed attempt changes nothing. Disconnecting a subscription only switches it off here; the program, its sign-in and its files are
/// not touched.
@MainActor @Observable
final class AIConnection {
    /// The way that is connected, or nil.
    private(set) var connectedKind: AIProviderKind?
    /// The way the AI pane shows. Picking one connects and disconnects nothing.
    private(set) var selected: AIProviderKind
    /// True when an API key is in the Keychain. It stays there while a subscription is connected, and goes when the server is disconnected.
    private(set) var hasSavedKey = false
    /// The model ids the server listed when the person last connected or the settings last asked for them again.
    private(set) var models: [String] = []
    /// What waits for the person's consent.
    private(set) var consent: AIPaneState.Consent?
    /// What the last attempt to connect, or to save a change, ended in, while it is under way or failed. A way without an entry is
    /// shown as connected when it is.
    private var attempts: [AIProviderKind: AIPaneState.Status] = [:]
    /// What is known about the program of each subscription, from the last time it was looked for.
    private var tools: [AIProviderKind: AIPaneState.Tool] = [:]

    private struct ServerAttempt {
        var endpoint: AIEndpoint
        var address: String
        var apiKey: String
        var model: String
    }

    private enum Attempt {
        case server(ServerAttempt)
        case subscription(AIProviderKind, model: String)

        var kind: AIProviderKind {
            switch self {
            case .server: .server
            case .subscription(let kind, _): kind
            }
        }
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let keys: any AIKeyStore
    @ObservationIgnored private let http: any HTTPClient
    @ObservationIgnored private let subscriptionTools: SubscriptionTools
    @ObservationIgnored private var awaitingConsent: Attempt?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var toolChecks: [AIProviderKind: Task<Void, Never>] = [:]

    init(settings: AppSettings, keys: any AIKeyStore, http: any HTTPClient, tools: SubscriptionTools = SubscriptionTools()) {
        self.settings = settings
        self.keys = keys
        self.http = http
        subscriptionTools = tools
        let kind = settings.aiProvider
        selected = kind
        if settings.aiConnected, kind.isSubscription || AIEndpoint(address: settings.aiAddress) != nil {
            connectedKind = kind
        }
        hasSavedKey = (try? keys.load())?.isEmpty == false
    }

    var isConnected: Bool { connectedKind != nil }

    /// The server notes and Ask send text to, or nil while the server is not the way that is connected.
    var endpoint: AIEndpoint? {
        connectedKind == .server ? AIEndpoint(address: settings.aiAddress) : nil
    }

    /// The subscription that is connected, or nil.
    var subscription: AIProviderKind? {
        connectedKind.flatMap { $0.isSubscription ? $0 : nil }
    }

    /// The connected AI, ready to use. A server's key is read from the Keychain each time, so the key is not held in memory, and a
    /// subscription's program is looked for each time, so a program that was moved is still found.
    var connectedAI: ConnectedAI? {
        guard let kind = connectedKind else { return nil }
        if kind.isSubscription {
            let model = settings.subscriptionModel(for: kind)
            guard let provider = subscriptionTools.provider(for: kind, chosenPath: settings.toolPath(for: kind), model: model) else { return nil }
            return ConnectedAI(provider: provider, source: AISource(subscription: kind, model: model))
        }
        guard let endpoint else { return nil }
        let model = settings.aiModel
        let key = (try? keys.load()) ?? ""
        return ConnectedAI(
            provider: OpenAICompatibleClient(http: http, endpoint: endpoint, apiKey: key, model: model),
            source: AISource(model: model, endpoint: endpoint))
    }

    /// What the pane shows for the selected way.
    var status: AIPaneState.Status { status(for: selected) }

    func status(for kind: AIProviderKind) -> AIPaneState.Status {
        if let attempt = attempts[kind] { return attempt }
        guard connectedKind == kind else { return .notConnected }
        return .connected(host: kind.isSubscription ? kind.sourceHost : endpoint?.host ?? "")
    }

    /// What is known about the program of a subscription.
    func tool(for kind: AIProviderKind) -> AIPaneState.Tool {
        tools[kind] ?? .checking
    }

    // MARK: Actions

    /// Shows the form of another way, and for a subscription looks for its program and asks whether it is signed in.
    func select(_ kind: AIProviderKind) {
        selected = kind
        if kind.isSubscription { checkTool(kind) }
    }

    /// The pane was shown: asks again for what is not kept when the app quits, the server's models or a subscription's program.
    func appeared() {
        refreshModels()
        if selected.isSubscription { checkTool(selected) }
    }

    /// Uses the program the person chose for a subscription, and asks whether it is signed in.
    func chooseTool(at url: URL, for kind: AIProviderKind) {
        settings.setToolPath(url.path, for: kind)
        checkTool(kind)
    }

    /// Checks the way with what the person entered and, when it works, saves that and connects. For the server that is the address,
    /// the API key and the model: an empty `apiKey` keeps the saved key, but only for the address it was saved for. For a subscription
    /// it is the model alone, empty for the tool's own default; the program must be found and signed in.
    func connect(_ kind: AIProviderKind, address: String = "", apiKey: String = "", model: String) {
        guard status(for: kind) != .connecting else { return }
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .server:
            let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let endpoint = AIEndpoint(address: address) else {
                attempts[.server] = .failed(.invalidAddress)
                return
            }
            let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = typedKey.isEmpty ? savedKey(for: endpoint) : typedKey
            let attempt = Attempt.server(ServerAttempt(endpoint: endpoint, address: address, apiKey: key, model: model))
            if !endpoint.isLocal, !isConnected(to: endpoint) {
                awaitingConsent = attempt
                consent = .server(host: endpoint.host)
            } else {
                start(attempt)
            }
        case .codex, .antigravity:
            let attempt = Attempt.subscription(kind, model: model)
            if connectedKind == kind {
                start(attempt)
            } else {
                awaitingConsent = attempt
                consent = .subscription(kind)
            }
        }
    }

    func confirmConsent() {
        guard let attempt = awaitingConsent else { return }
        awaitingConsent = nil
        consent = nil
        start(attempt)
    }

    func cancelConsent() {
        awaitingConsent = nil
        consent = nil
    }

    /// Asks the connected server for its models again, because the list is not kept when the app quits. The saved key is used, and a failure
    /// leaves the list and the status as they are. Does nothing while the server is not connected, a connection is being made or this is under way.
    func refreshModels() {
        guard let endpoint, status(for: .server) != .connecting, refresh == nil else { return }
        let client = OpenAICompatibleClient(http: http, endpoint: endpoint, apiKey: (try? keys.load()) ?? "", model: settings.aiModel)
        refresh = Task { [weak self] in
            do {
                let listed = try await client.models()
                guard !Task.isCancelled else { return }
                self?.models = listed
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.app.error("listing the models failed: \(String(describing: error), privacy: .public)")
            }
            self?.refresh = nil
        }
    }

    /// Stops sending anything. The server's API key is removed; a subscription's program is left as it is. Notes that were written stay.
    func disconnect() {
        task?.cancel()
        task = nil
        refresh?.cancel()
        refresh = nil
        awaitingConsent = nil
        consent = nil
        attempts = [:]
        if connectedKind == .server {
            do {
                try keys.remove()
            } catch {
                AppLog.app.error("removing the API key failed: \(String(describing: error), privacy: .public)")
            }
            hasSavedKey = false
            models = []
        }
        settings.aiConnected = false
        connectedKind = nil
    }

    // MARK: Connecting

    /// The saved key, when `endpoint` is the server it was saved for.
    private func savedKey(for endpoint: AIEndpoint) -> String {
        guard let saved = AIEndpoint(address: settings.aiAddress), saved.allows(endpoint.baseURL) else { return "" }
        return (try? keys.load()) ?? ""
    }

    /// Whether the connection that is on already goes to the server of `endpoint`, so its owner has agreed to send text there.
    private func isConnected(to endpoint: AIEndpoint) -> Bool {
        guard let current = self.endpoint else { return false }
        return current.allows(endpoint.baseURL)
    }

    private func start(_ attempt: Attempt) {
        // The list that is asked for now replaces whatever an earlier question about the models is still waiting for, and an attempt
        // that is still under way for another way is given up.
        refresh?.cancel()
        refresh = nil
        task?.cancel()
        attempts = attempts.filter { $0.value != .connecting }
        attempts[attempt.kind] = .connecting
        task = Task { [weak self, http, subscriptionTools, settings] in
            switch attempt {
            case .server(let attempt):
                let client = OpenAICompatibleClient(http: http, endpoint: attempt.endpoint, apiKey: attempt.apiKey, model: attempt.model)
                do {
                    let listed = try await client.models()
                    // A server that lists models and does not list this one cannot answer; one that lists none is taken at its word.
                    if !listed.isEmpty, !listed.contains(attempt.model) { throw AIError.modelNotListed(attempt.model) }
                    try Task.checkCancellation()
                    self?.connected(attempt, models: listed)
                } catch is CancellationError {
                    return
                } catch let error as AIError {
                    self?.failed(.server, error)
                } catch {
                    self?.failed(.server, .offline)
                }
            case .subscription(let kind, let model):
                // No request is made: each one counts against the person's plan. The program is found, and asked who is signed in.
                let report = await subscriptionTools.inspect(kind, chosenPath: settings.toolPath(for: kind))
                guard !Task.isCancelled else { return }
                self?.connected(kind, model: model, report: report)
            }
        }
    }

    private func connected(_ attempt: ServerAttempt, models: [String]) {
        do {
            if attempt.apiKey.isEmpty { try keys.remove() } else { try keys.save(attempt.apiKey) }
        } catch {
            AppLog.app.error("saving the API key failed: \(String(describing: error), privacy: .public)")
            failed(.server, .keyNotSaved)
            return
        }
        settings.aiProvider = .server
        settings.aiAddress = attempt.address
        settings.aiModel = attempt.model
        settings.aiConnected = true
        connectedKind = .server
        hasSavedKey = !attempt.apiKey.isEmpty
        self.models = models
        attempts[.server] = nil
    }

    private func connected(_ kind: AIProviderKind, model: String, report: ToolReport?) {
        tools[kind] = Self.tool(for: report)
        guard let report else {
            failed(kind, .toolNotFound(kind))
            return
        }
        guard case .signedIn = report.signIn else {
            failed(kind, .notSignedIn(kind))
            return
        }
        if connectedKind == .server {
            refresh?.cancel()
            refresh = nil
            models = []
        }
        settings.aiProvider = kind
        settings.setSubscriptionModel(model, for: kind)
        settings.aiConnected = true
        connectedKind = kind
        attempts[kind] = nil
    }

    private func failed(_ kind: AIProviderKind, _ error: AIError) {
        attempts[kind] = .failed(error)
    }

    // MARK: Programs

    /// Looks for the program of a subscription and asks it who is signed in, off the main thread. A check that is under way is replaced.
    private func checkTool(_ kind: AIProviderKind) {
        toolChecks[kind]?.cancel()
        tools[kind] = .checking
        let chosenPath = settings.toolPath(for: kind)
        toolChecks[kind] = Task { [weak self, subscriptionTools] in
            let report = await subscriptionTools.inspect(kind, chosenPath: chosenPath)
            guard !Task.isCancelled else { return }
            self?.tools[kind] = Self.tool(for: report)
            self?.toolChecks[kind] = nil
        }
    }

    private static func tool(for report: ToolReport?) -> AIPaneState.Tool {
        guard let report else { return .notFound }
        return .found(path: (report.executable.path as NSString).abbreviatingWithTildeInPath, version: report.version, signIn: report.signIn)
    }
}
