// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// Talks to a server that offers the OpenAI Chat Completions API: OpenAI itself, or a local server such as Ollama or LM Studio.
///
/// Requests ask for a strict JSON schema and nothing else: no temperature, token limit or reasoning setting, so the model's own
/// defaults apply. Nothing is streamed. The API key is sent as a bearer token, and not at all when it is empty.
public struct OpenAICompatibleClient: LLMProvider {
    private let http: any HTTPClient
    private let endpoint: AIEndpoint
    private let apiKey: String
    private let model: String

    public init(http: any HTTPClient, endpoint: AIEndpoint, apiKey: String, model: String) {
        self.http = http
        self.endpoint = endpoint
        self.apiKey = apiKey
        self.model = model
    }

    public func complete(system: String, user: String, images: [Data], schema: ResponseSchema) async throws -> Data {
        guard let schemaObject = try? JSONSerialization.jsonObject(with: Data(schema.json.utf8)) else { throw AIError.badAnswer }
        // Text alone is sent as plain text. With pictures the message is a list of parts: the text, then each picture in full detail.
        let pictures: [[String: Any]] = images.map {
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\($0.base64EncodedString())", "detail": "high"]]
        }
        let content: Any = images.isEmpty ? user : [["type": "text", "text": user]] + pictures
        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "system", "content": system], ["role": "user", "content": content]],
            "response_format": ["type": "json_schema", "json_schema": ["name": schema.name, "strict": true, "schema": schemaObject]],
        ]
        var request = URLRequest(url: endpoint.chatCompletionsURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let data = try await send(request)
        guard let choice = (try? JSONDecoder().decode(Completion.self, from: data))?.choices.first else { throw AIError.badAnswer }
        if let refusal = choice.message.refusal, !refusal.isEmpty { throw AIError.declined }
        if choice.finishReason == "length" { throw AIError.cutOff }
        guard let content = choice.message.content, !content.isEmpty else { throw AIError.badAnswer }
        return Data(content.utf8)
    }

    /// The ids of the models the server lists, sorted. Empty when the server lists none.
    public func models() async throws -> [String] {
        let data = try await send(URLRequest(url: endpoint.modelsURL))
        guard let list = try? JSONDecoder().decode(ModelList.self, from: data) else { throw AIError.badAnswer }
        return list.data.map(\.id).sorted()
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var request = request
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await http.send(request, to: endpoint)
        } catch let error as URLError {
            throw Self.error(for: error)
        } catch HTTPClientError.invalidRequest {
            throw AIError.invalidAddress
        } catch is HTTPClientError {
            throw AIError.badAnswer
        }
        switch response.statusCode {
        case 200..<300: return data
        case 401: throw AIError.unauthorized
        case 404: throw AIError.notFound
        case 429: throw AIError.rateLimited
        default: throw AIError.unexpected(status: response.statusCode, message: Self.message(in: data))
        }
    }

    private static func error(for error: URLError) -> any Error {
        switch error.code {
        case .cancelled: CancellationError()
        case .timedOut: AIError.timedOut
        default: AIError.offline
        }
    }

    /// The server's own words for what went wrong, when it used the OpenAI error body.
    private static func message(in data: Data) -> String? {
        guard let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.message?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty
        else { return nil }
        return String(message.prefix(300))
    }

    private struct Completion: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                var content: String?
                var refusal: String?
            }

            var message: Message
            var finishReason: String?

            private enum CodingKeys: String, CodingKey {
                case message
                case finishReason = "finish_reason"
            }
        }

        var choices: [Choice]
    }

    private struct ModelList: Decodable {
        struct Model: Decodable { var id: String }

        var data: [Model]
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { var message: String? }

        var error: Detail
    }
}
