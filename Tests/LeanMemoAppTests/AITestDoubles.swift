// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import LeanMemoAI
import LeanMemoCore
import Synchronization

/// Answers every request to the AI endpoint from a closure, after an optional delay, and records it. Nothing here opens a connection.
final class StubHTTP: HTTPClient {
    typealias Responder = @Sendable (URLRequest) -> (status: Int, body: String)

    private let responder: Responder
    private let delay: Duration
    private let recorded = Mutex<[URLRequest]>([])

    init(delay: Duration = .zero, _ responder: @escaping Responder) {
        self.delay = delay
        self.responder = responder
    }

    /// A server that lists `models`.
    convenience init(models: [String], delay: Duration = .zero) {
        let list = models.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
        self.init(delay: delay) { _ in (200, #"{"data":[\#(list)]}"#) }
    }

    var requests: [URLRequest] { recorded.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw HTTPClientError.invalidRequest
    }

    func send(_ request: URLRequest, to endpoint: AIEndpoint) async throws -> (Data, HTTPURLResponse) {
        recorded.withLock { $0.append(request) }
        if delay > .zero { try await Task.sleep(for: delay) }
        let (status, body) = responder(request)
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw HTTPClientError.invalidResponse
        }
        return (Data(body.utf8), response)
    }
}

/// A key store in memory, so no test touches the Keychain.
final class MemoryKeyStore: AIKeyStore {
    private let key: Mutex<String?>
    private let failsToSave: Bool

    init(key: String? = nil, failsToSave: Bool = false) {
        self.key = Mutex(key)
        self.failsToSave = failsToSave
    }

    /// What is stored now.
    var stored: String? { key.withLock { $0 } }

    func load() throws -> String? { stored }

    func save(_ key: String) throws {
        if failsToSave { throw AIKeyStoreError(status: -1) }
        self.key.withLock { $0 = key }
    }

    func remove() throws { key.withLock { $0 = nil } }
}

/// A model that answers from a closure per schema name, after an optional delay, and records what it was asked.
final class ScriptedProvider: LLMProvider {
    private let answer: @Sendable (String) throws -> String
    private let delay: Duration
    /// One request the model was asked.
    struct Request: Equatable {
        var schema: String
        var system: String
        var user: String
        var images: [Data]
    }

    private let state = Mutex((requests: [Request](), inFlight: 0, mostInFlight: 0))

    init(delay: Duration = .zero, answer: @escaping @Sendable (String) throws -> String) {
        self.delay = delay
        self.answer = answer
    }

    /// Always answers with `json`.
    convenience init(_ json: String, delay: Duration = .zero) {
        self.init(delay: delay) { _ in json }
    }

    /// The schema names the model was asked with, in order.
    var calls: [String] { state.withLock { $0.requests.map(\.schema) } }
    var requests: [Request] { state.withLock { $0.requests } }
    var mostInFlight: Int { state.withLock { $0.mostInFlight } }

    func complete(system: String, user: String, images: [Data], schema: ResponseSchema) async throws -> Data {
        state.withLock {
            $0.requests.append(Request(schema: schema.name, system: system, user: user, images: images))
            $0.inFlight += 1
            $0.mostInFlight = max($0.mostInFlight, $0.inFlight)
        }
        defer { state.withLock { $0.inFlight -= 1 } }
        // A real model keeps answering a request that nobody waits for any more, so a cancelled sleep does not end this call early.
        if delay > .zero { try? await Task.sleep(for: delay) }
        return Data(try answer(schema.name).utf8)
    }
}

let notesJSON = """
    {"title":null,"summary":"The team agreed.","participants":[],"topics":[],"decisions":[],"actionItems":[],"openQuestions":[],\
    "companies":[],"placeMentioned":null}
    """

/// The answer of the model to a request for the description of a screenshot.
let descriptionJSON = """
    {"kind":"slide","app":"Keynote","title":"Launch checklist","description":"A slide with four launch items.","people":[],\
    "companies":["Northwind"],"keywords":["launch"]}
    """

/// Runs no program. It answers each call from a closure and records what it was asked.
final class StubCommandRunner: CommandRunner {
    struct Call: Equatable {
        var executable: URL
        var arguments: [String]
    }

    typealias Responder = @Sendable (Call) -> CommandResult

    private let responder: Responder
    private let recorded = Mutex<[Call]>([])

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    /// Tools that report their version and, unless a flag says otherwise, that they are signed in.
    static func tools(codexSignedIn: Bool = true, antigravitySignedIn: Bool = true) -> StubCommandRunner {
        StubCommandRunner { call in
            let isCodex = call.executable.lastPathComponent == "codex"
            switch call.arguments {
            case ["--version"]:
                return CommandResult(exitCode: 0, standardOutput: Data((isCodex ? "codex-cli 0.174.0\n" : "1.5.26\n").utf8))
            case ["login", "status"]:
                return codexSignedIn
                    ? CommandResult(exitCode: 0, standardError: Data("Logged in using ChatGPT\n".utf8))
                    : CommandResult(exitCode: 1, standardError: Data("Not logged in\n".utf8))
            case ["usage", "--json"]:
                let status = antigravitySignedIn ? "SUCCESS" : "ERROR"
                return CommandResult(exitCode: 0, standardOutput: Data(#"{"status":"\#(status)"}"#.utf8))
            default:
                return CommandResult(exitCode: 99)
            }
        }
    }

    var calls: [Call] { recorded.withLock { $0 } }

    func run(
        _ executable: URL, arguments: [String], workingDirectory: URL, environment: [String: String], input: Data?, timeLimit: Duration
    ) async throws -> CommandResult {
        let call = Call(executable: executable, arguments: arguments)
        recorded.withLock { $0.append(call) }
        return responder(call)
    }
}

/// A file system in memory for finding tools: the files that may be run.
struct FakeToolFileSystem: ToolFileSystem {
    var executables: Set<String>

    func isExecutableFile(atPath path: String) -> Bool { executables.contains(path) }
    func contentsOfDirectory(atPath path: String) -> [String] { [] }
}
