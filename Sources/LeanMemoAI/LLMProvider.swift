// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// The shape of the JSON a model must answer with, as JSON Schema text. The schemas are strict: every property is required,
/// no other property is allowed, and a value that may be missing is a union with `null`.
public struct ResponseSchema: Equatable, Sendable {
    public let name: String
    public let json: String

    public init(name: String, json: String) {
        self.name = name
        self.json = json
    }
}

/// A language model that answers with JSON.
public protocol LLMProvider: Sendable {
    /// Sends the instructions, the text and the pictures that go with it, and returns the JSON the model answered with. Each
    /// picture is JPEG data; `images` is empty when the request is text only. Throws `AIError` when it cannot.
    func complete(system: String, user: String, images: [Data], schema: ResponseSchema) async throws -> Data
}

/// The AI the person connected, ready to use: the provider, and where it sends text.
public struct ConnectedAI: Sendable {
    public var provider: any LLMProvider
    public var source: AISource

    public init(provider: any LLMProvider, source: AISource) {
        self.provider = provider
        self.source = source
    }
}
