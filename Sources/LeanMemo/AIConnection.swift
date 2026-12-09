// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoAI
import LeanMemoCore
import LeanMemoUI
import Observation

/// The connection to the OpenAI-compatible server the person chose: connecting and disconnecting, and the AI that notes and Ask use.
///
/// Nothing is connected until the person connects. Connecting a server that is not on this Mac first waits for their consent, and
/// the settings are written only once the server has answered, so a failed attempt changes nothing.
@MainActor @Observable
final class AIConnection {
    private(set) var isConnected: Bool
    private(set) var status = AIPaneState.Status.notConnected
    private(set) var hasSavedKey = false
    /// The model ids the server listed when the person last connected or the settings last asked for them again.
    private(set) var models: [String] = []
    /// The host that waits for the person's consent.
    private(set) var consentHost: String?

    private struct Attempt {
        var endpoint: AIEndpoint
        var address: String
        var apiKey: String
        var model: String
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let keys: any AIKeyStore
    @ObservationIgnored private let http: any HTTPClient
    @ObservationIgnored private var awaitingConsent: Attempt?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?

    init(settings: AppSettings, keys: any AIKeyStore, http: any HTTPClient) {
        self.settings = settings
        self.keys = keys
        self.http = http
        let endpoint = AIEndpoint(address: settings.aiAddress)
        isConnected = settings.aiConnected && endpoint != nil
        if isConnected, let endpoint {
            status = .connected(host: endpoint.host)
            hasSavedKey = (try? keys.load())?.isEmpty == false
        }
    }

    /// The server notes and Ask send text to, or nil while nothing is connected.
    var endpoint: AIEndpoint? {
        isConnected ? AIEndpoint(address: settings.aiAddress) : nil
    }

    /// The connected AI, ready to use. It reads the saved key from the Keychain each time, so the key is not held in memory.
    var connectedAI: ConnectedAI? {
        guard let endpoint else { return nil }
        let model = settings.aiModel
        let key = (try? keys.load()) ?? ""
        return ConnectedAI(
            provider: OpenAICompatibleClient(http: http, endpoint: endpoint, apiKey: key, model: model),
            source: AISource(model: model, endpoint: endpoint))
    }

    // MARK: Actions

    /// Checks the server with what is in the fields and, when it accepts them, saves them and connects. An empty `apiKey` keeps the saved
    /// key, but only for the address it was saved for.
    func connect(address: String, apiKey: String, model: String) {
        guard status != .connecting else { return }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let endpoint = AIEndpoint(address: address) else {
            status = .failed(.invalidAddress)
            return
        }
        let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = typedKey.isEmpty ? savedKey(for: endpoint) : typedKey
        let attempt = Attempt(endpoint: endpoint, address: address, apiKey: key, model: model)
        if !endpoint.isLocal, !isConnected(to: endpoint) {
            awaitingConsent = attempt
            consentHost = endpoint.host
        } else {
            start(attempt)
        }
    }

    func confirmConsent() {
        guard let attempt = awaitingConsent else { return }
        awaitingConsent = nil
        consentHost = nil
        start(attempt)
    }

    func cancelConsent() {
        awaitingConsent = nil
        consentHost = nil
    }

    /// Asks the connected server for its models again, because the list is not kept when the app quits. The saved key is used, and a failure
    /// leaves the list and the status as they are. Does nothing while nothing is connected, a connection is being made or this is under way.
    func refreshModels() {
        guard let endpoint, status != .connecting, refresh == nil else { return }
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

    /// Stops sending anything and removes the API key. Notes that were written stay.
    func disconnect() {
        task?.cancel()
        task = nil
        refresh?.cancel()
        refresh = nil
        awaitingConsent = nil
        consentHost = nil
        do {
            try keys.remove()
        } catch {
            AppLog.app.error("removing the API key failed: \(String(describing: error), privacy: .public)")
        }
        settings.aiConnected = false
        isConnected = false
        hasSavedKey = false
        models = []
        status = .notConnected
    }

    // MARK: Connecting

    private func savedKey(for endpoint: AIEndpoint) -> String {
        guard isConnected(to: endpoint) else { return "" }
        return (try? keys.load()) ?? ""
    }

    /// Whether the connection that is on already goes to the server of `endpoint`, so its owner has agreed to send text there.
    private func isConnected(to endpoint: AIEndpoint) -> Bool {
        guard let current = self.endpoint else { return false }
        return current.allows(endpoint.baseURL)
    }

    private func start(_ attempt: Attempt) {
        // The list that is asked for now replaces whatever an earlier question about the models is still waiting for.
        refresh?.cancel()
        refresh = nil
        status = .connecting
        task = Task { [weak self, http] in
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
                self?.failed(error)
            } catch {
                self?.failed(.offline)
            }
        }
    }

    private func connected(_ attempt: Attempt, models: [String]) {
        do {
            if attempt.apiKey.isEmpty { try keys.remove() } else { try keys.save(attempt.apiKey) }
        } catch {
            AppLog.app.error("saving the API key failed: \(String(describing: error), privacy: .public)")
            failed(.keyNotSaved)
            return
        }
        settings.aiAddress = attempt.address
        settings.aiModel = attempt.model
        settings.aiConnected = true
        isConnected = true
        hasSavedKey = !attempt.apiKey.isEmpty
        self.models = models
        status = .connected(host: attempt.endpoint.host)
    }

    private func failed(_ error: AIError) {
        status = .failed(error)
    }
}
