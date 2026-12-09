// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Synchronization
import Testing
@testable import LeanMemoAI

/// Answers every request to the AI endpoint from a closure and records it. Nothing here opens a connection.
final class StubHTTPClient: HTTPClient {
    struct Sent {
        var request: URLRequest
        var endpoint: AIEndpoint
    }

    typealias Responder = @Sendable (URLRequest) throws -> (status: Int, body: String)

    private let responder: Responder
    private let recorded = Mutex<[Sent]>([])

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    convenience init(status: Int, body: String = "{}") {
        self.init { _ in (status, body) }
    }

    convenience init(error: any Error) {
        self.init { _ in throw error }
    }

    var sent: [Sent] { recorded.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw HTTPClientError.invalidRequest
    }

    func send(_ request: URLRequest, to endpoint: AIEndpoint) async throws -> (Data, HTTPURLResponse) {
        recorded.withLock { $0.append(Sent(request: request, endpoint: endpoint)) }
        let (status, body) = try responder(request)
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw HTTPClientError.invalidResponse
        }
        return (Data(body.utf8), response)
    }
}

/// A model that answers from a script, one answer per schema name, and records what it was asked.
final class StubProvider: LLMProvider {
    struct Call: Equatable {
        var system: String
        var user: String
        var schema: String
        var images: [Data] = []
    }

    private let answers: Mutex<[String: [Result<String, AIError>]]>
    private let recorded = Mutex<[Call]>([])

    /// `answers` are used in order for each schema name; the last one repeats.
    init(_ answers: [String: [Result<String, AIError>]] = [:]) {
        self.answers = Mutex(answers)
    }

    convenience init(_ schema: String, answers: String...) {
        self.init([schema: answers.map { .success($0) }])
    }

    var calls: [Call] { recorded.withLock { $0 } }

    func complete(system: String, user: String, images: [Data], schema: ResponseSchema) async throws -> Data {
        recorded.withLock { $0.append(Call(system: system, user: user, schema: schema.name, images: images)) }
        let next = answers.withLock { answers -> Result<String, AIError>? in
            guard var queue = answers[schema.name], !queue.isEmpty else { return nil }
            let first = queue.count > 1 ? queue.removeFirst() : queue[0]
            answers[schema.name] = queue
            return first
        }
        guard let next else { throw AIError.badAnswer }
        return Data(try next.get().utf8)
    }
}

/// 2026-12-08 14:00:00 UTC plus an offset in seconds.
func date(_ offset: TimeInterval = 0) -> Date {
    Date(timeIntervalSince1970: 1_796_738_400 + offset)
}

let utcCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
}()

func makeStore(_ root: URL) throws -> SessionStore {
    SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
}

func withTemporaryDirectory<Result>(_ body: (URL) async throws -> Result) async throws -> Result {
    let url = FileManager.default.temporaryDirectory.appending(path: "LeanMemoAITests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    return try await body(url)
}

/// Runs no program. It answers each call from a closure and records what it was asked, with the files that were in the working
/// directory at that moment.
final class StubCommandRunner: CommandRunner {
    struct Call: Equatable {
        var executable: URL
        var arguments: [String]
        var workingDirectory: URL
        var environment: [String: String]
        var input: Data?
        var timeLimit: Duration
        /// The files in the working directory when the program was started, by name.
        var files: [String: Data]

        var inputText: String { String(decoding: input ?? Data(), as: UTF8.self) }
    }

    typealias Responder = @Sendable (Call) async throws -> CommandResult

    private let responder: Responder
    private let recorded = Mutex<[Call]>([])

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    convenience init(_ result: CommandResult) {
        self.init { _ in result }
    }

    var calls: [Call] { recorded.withLock { $0 } }

    func run(
        _ executable: URL, arguments: [String], workingDirectory: URL, environment: [String: String], input: Data?, timeLimit: Duration
    ) async throws -> CommandResult {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: workingDirectory.path)) ?? []
        let files = Dictionary(uniqueKeysWithValues: names.compactMap { name in
            (try? Data(contentsOf: workingDirectory.appending(path: name))).map { (name, $0) }
        })
        let call = Call(
            executable: executable, arguments: arguments, workingDirectory: workingDirectory, environment: environment, input: input,
            timeLimit: timeLimit, files: files)
        recorded.withLock { $0.append(call) }
        return try await responder(call)
    }
}

extension CommandResult {
    init(exitCode: Int32 = 0, output: String = "", error: String = "") {
        self.init(exitCode: exitCode, standardOutput: Data(output.utf8), standardError: Data(error.utf8))
    }
}

/// A file system in memory for finding tools: the files that may be run, and the names in folders.
struct FakeFileSystem: ToolFileSystem {
    var executables: Set<String> = []
    var folders: [String: [String]] = [:]

    func isExecutableFile(atPath path: String) -> Bool { executables.contains(path) }
    func contentsOfDirectory(atPath path: String) -> [String] { folders[path] ?? [] }
}

let fakeTool = URL(filePath: "/Users/test/.local/bin/tool")

/// The path with every symlink resolved, as `realpath` gives it: `/private/var/…` for what the temporary folder calls `/var/…`.
func realPath(_ url: URL) -> String {
    guard let resolved = realpath(url.path, nil) else { return url.path }
    defer { free(resolved) }
    return String(cString: resolved)
}
