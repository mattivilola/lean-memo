// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoAI

@Suite struct OpenAICompatibleClientTests {
    private let schema = ResponseSchema(
        name: "thing",
        json: #"{"type":"object","properties":{"a":{"type":"string"}},"required":["a"],"additionalProperties":false}"#)

    private func client(
        _ http: StubHTTPClient, address: String = "https://api.openai.com/v1", key: String = "sk-test", model: String = "gpt-6-luna"
    ) throws -> OpenAICompatibleClient {
        OpenAICompatibleClient(http: http, endpoint: try #require(AIEndpoint(address: address)), apiKey: key, model: model)
    }

    private func completion(_ content: String?, refusal: String? = nil, finish: String = "stop") throws -> String {
        var message: [String: Any] = ["role": "assistant"]
        message["content"] = content ?? NSNull()
        if let refusal { message["refusal"] = refusal }
        let object: [String: Any] = ["choices": [["index": 0, "message": message, "finish_reason": finish]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func bodyObject(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func complete(_ client: OpenAICompatibleClient) async throws -> String {
        String(decoding: try await client.complete(system: "rules", user: "text", images: [], schema: schema), as: UTF8.self)
    }

    // MARK: Request

    @Test func aRequestAsksForAStrictJSONSchemaAndNothingElse() async throws {
        let http = StubHTTPClient(status: 200, body: try completion(#"{"a":"b"}"#))
        let answer = try await client(http).complete(system: "Be careful.", user: "The transcript.", images: [], schema: schema)
        #expect(String(decoding: answer, as: UTF8.self) == #"{"a":"b"}"#)

        let sent = try #require(http.sent.first)
        #expect(http.sent.count == 1)
        #expect(sent.request.httpMethod == "POST")
        #expect(sent.request.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(sent.request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(sent.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(sent.endpoint.host == "api.openai.com")

        let body = try bodyObject(sent.request)
        #expect(Set(body.keys) == ["model", "messages", "response_format"])
        #expect(body["model"] as? String == "gpt-6-luna")
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages == [["role": "system", "content": "Be careful."], ["role": "user", "content": "The transcript."]])
        let format = try #require(body["response_format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let jsonSchema = try #require(format["json_schema"] as? [String: Any])
        #expect(Set(jsonSchema.keys) == ["name", "strict", "schema"])
        #expect(jsonSchema["name"] as? String == "thing")
        #expect(jsonSchema["strict"] as? Bool == true)
        let sentSchema = try #require(jsonSchema["schema"] as? [String: Any])
        #expect(sentSchema["additionalProperties"] as? Bool == false)
        #expect(sentSchema["required"] as? [String] == ["a"])
    }

    @Test func picturesAreSentAsPartsAfterTheTextInFullDetail() async throws {
        let http = StubHTTPClient(status: 200, body: try completion(#"{"a":"b"}"#))
        let first = Data([0xFF, 0xD8, 0x01]), second = Data([0xFF, 0xD8, 0x02])
        _ = try await client(http).complete(system: "Be careful.", user: "What is shown?", images: [first, second], schema: schema)

        let sent = try #require(http.sent.first)
        let messages = try #require(try bodyObject(sent.request)["messages"] as? [[String: Any]])
        #expect(messages.first?["content"] as? String == "Be careful.")
        let parts = try #require(messages.last?["content"] as? [[String: Any]])
        #expect(parts.count == 3)
        #expect(parts[0]["type"] as? String == "text")
        #expect(parts[0]["text"] as? String == "What is shown?")
        for (part, image) in zip(parts.dropFirst(), [first, second]) {
            #expect(part["type"] as? String == "image_url")
            let picture = try #require(part["image_url"] as? [String: String])
            #expect(picture == ["url": "data:image/jpeg;base64,\(image.base64EncodedString())", "detail": "high"])
        }
    }

    @Test func noAuthorizationHeaderIsSentWithoutAKey() async throws {
        let http = StubHTTPClient(status: 200, body: try completion("{}"))
        _ = try await complete(client(http, address: "http://localhost:11434/v1", key: ""))
        let sent = try #require(http.sent.first)
        #expect(sent.request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sent.request.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
    }

    @Test func theModelNameIsWhatThePersonChose() async throws {
        let http = StubHTTPClient(status: 200, body: try completion("{}"))
        _ = try await complete(client(http, model: "llama3.1:8b"))
        let body = try bodyObject(try #require(http.sent.first).request)
        #expect(body["model"] as? String == "llama3.1:8b")
    }

    // MARK: Answer

    @Test func theAnswerIsTheTextOfTheFirstChoice() async throws {
        let http = StubHTTPClient(status: 200, body: try completion(#"{"a":"Hyvää päivää"}"#))
        #expect(try await complete(client(http)) == #"{"a":"Hyvää päivää"}"#)
    }

    @Test func aRefusalIsDeclined() async throws {
        let http = StubHTTPClient(status: 200, body: try completion(nil, refusal: "I can't help with that."))
        await #expect(throws: AIError.declined) { try await complete(client(http)) }
    }

    @Test func anAnswerCutOffByTheLengthIsRefused() async throws {
        let http = StubHTTPClient(status: 200, body: try completion(#"{"a":"par"#, finish: "length"))
        await #expect(throws: AIError.cutOff) { try await complete(client(http)) }
    }

    @Test(arguments: [#"{"choices":[]}"#, "{}", "<html>Welcome</html>", "", #"{"choices":[{"message":{"content":null}}]}"#, #"{"choices":[{"message":{"content":""}}]}"#])
    func anythingButACompletionWithTextIsABadAnswer(body: String) async throws {
        let http = StubHTTPClient(status: 200, body: body)
        await #expect(throws: AIError.badAnswer) { try await complete(client(http)) }
    }

    // MARK: Errors

    @Test func eachStatusHasItsOwnError() async throws {
        let errorBody = #"{"error":{"message":"Nope.","type":"x","code":"y"}}"#
        for (status, expected) in [(401, AIError.unauthorized), (404, .notFound), (429, .rateLimited)] {
            let http = StubHTTPClient(status: status, body: errorBody)
            await #expect(throws: expected) { try await complete(client(http)) }
        }
        let http = StubHTTPClient(status: 500, body: errorBody)
        await #expect(throws: AIError.unexpected(status: 500, message: "Nope.")) { try await complete(client(http)) }
    }

    @Test func anotherStatusWithoutTheOpenAIErrorBodyHasNoMessage() async throws {
        for body in ["", "Bad gateway", "<html></html>", #"{"detail":"x"}"#, #"{"error":"flat"}"#, #"{"error":{"message":"  "}}"#] {
            let http = StubHTTPClient(status: 502, body: body)
            await #expect(throws: AIError.unexpected(status: 502, message: nil)) { try await complete(client(http)) }
        }
    }

    @Test func aLongServerMessageIsShortened() async throws {
        let http = StubHTTPClient(status: 400, body: #"{"error":{"message":"\#(String(repeating: "x", count: 1_000))"}}"#)
        await #expect(throws: AIError.unexpected(status: 400, message: String(repeating: "x", count: 300))) { try await complete(client(http)) }
    }

    @Test func transportFailuresAreOfflineOrTimedOutOrCancelled() async throws {
        for code in [URLError.Code.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .secureConnectionFailed] {
            await #expect(throws: AIError.offline) { try await complete(client(StubHTTPClient(error: URLError(code)))) }
        }
        await #expect(throws: AIError.timedOut) { try await complete(client(StubHTTPClient(error: URLError(.timedOut)))) }
        await #expect(throws: CancellationError.self) { try await complete(client(StubHTTPClient(error: URLError(.cancelled)))) }
    }

    @Test func aRequestTheClientRefusedMeansTheAddressIsWrong() async throws {
        await #expect(throws: AIError.invalidAddress) { try await complete(client(StubHTTPClient(error: HTTPClientError.invalidRequest))) }
        await #expect(throws: AIError.badAnswer) { try await complete(client(StubHTTPClient(error: HTTPClientError.invalidResponse))) }
    }

    // MARK: Models

    @Test func modelsAreListedSortedFromTheModelsURL() async throws {
        let http = StubHTTPClient(status: 200, body: #"{"object":"list","data":[{"id":"gpt-6-sol","object":"model"},{"id":"gpt-6-luna"},{"id":"gpt-6-aurora"}]}"#)
        let models = try await client(http, address: "https://api.openai.com/v1/").models()
        #expect(models == ["gpt-6-aurora", "gpt-6-luna", "gpt-6-sol"])
        let sent = try #require(http.sent.first)
        #expect(sent.request.url?.absoluteString == "https://api.openai.com/v1/models")
        #expect(sent.request.httpMethod == nil || sent.request.httpMethod == "GET")
        #expect(sent.request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
    }

    @Test func anEmptyListIsNotAnError() async throws {
        #expect(try await client(StubHTTPClient(status: 200, body: #"{"object":"list","data":[]}"#)).models() == [])
    }

    @Test func modelsReportTheSameErrors() async throws {
        await #expect(throws: AIError.unauthorized) { try await client(StubHTTPClient(status: 401)).models() }
        await #expect(throws: AIError.notFound) { try await client(StubHTTPClient(status: 404)).models() }
        await #expect(throws: AIError.badAnswer) { try await client(StubHTTPClient(status: 200, body: "<html></html>")).models() }
        await #expect(throws: AIError.offline) { try await client(StubHTTPClient(error: URLError(.notConnectedToInternet))).models() }
    }

    // MARK: Schemas

    /// OpenAI's strict mode needs every property required and no other property allowed, at every level.
    @Test(arguments: [NotesWriter.schema, Asker.termsSchema, Asker.answerSchema])
    func everySchemaIsStrict(schema: ResponseSchema) throws {
        let root = try #require(JSONSerialization.jsonObject(with: Data(schema.json.utf8)) as? [String: Any])
        var objects = 0
        func check(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if dictionary["type"] as? String == "object" {
                    objects += 1
                    let properties = (dictionary["properties"] as? [String: Any]).map { Set($0.keys) }
                    #expect(properties != nil)
                    #expect((dictionary["required"] as? [String]).map(Set.init) == properties)
                    #expect(dictionary["additionalProperties"] as? Bool == false)
                }
                for value in dictionary.values { check(value) }
            } else if let array = node as? [Any] {
                for value in array { check(value) }
            }
        }
        check(root)
        #expect(objects >= 1)
        #expect(!schema.name.isEmpty)
    }
}
