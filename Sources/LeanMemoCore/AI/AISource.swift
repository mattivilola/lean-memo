// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Which model, on which server, wrote a result. It is shown under notes and answers.
public struct AISource: Equatable, Sendable {
    public var model: String
    public var host: String
    /// True when the server is on this Mac, so nothing was sent anywhere.
    public var isLocal: Bool

    public init(model: String, host: String, isLocal: Bool) {
        self.model = model
        self.host = host
        self.isLocal = isLocal
    }

    public init(model: String, endpoint: AIEndpoint) {
        self.init(model: model, host: endpoint.host, isLocal: endpoint.isLocal)
    }

    /// A subscription's result: the chosen model, or the tool's name while the tool's own default is used.
    public init(subscription kind: AIProviderKind, model: String) {
        self.init(model: model.isEmpty ? kind.toolName : model, host: kind.sourceHost, isLocal: false)
    }
}
