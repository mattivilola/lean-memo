// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// The folder that holds one request to a subscription tool: the schema and the pictures go in, and the tool may leave its answer.
struct RequestDirectory {
    /// The real path, with symlinks resolved (`/private/var/…`, not `/var/…`), because that is what a tool that is told to stay inside
    /// the folder compares against.
    let url: URL

    static func create() throws -> RequestDirectory {
        let url = FileManager.default.temporaryDirectory.appending(path: "LeanMemoAI/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // `URL.resolvingSymlinksInPath` turns `/private/var` back into `/var`, so the system call is used.
        guard let resolved = realpath(url.path, nil) else { return RequestDirectory(url: url) }
        defer { free(resolved) }
        return RequestDirectory(url: URL(filePath: String(cString: resolved), directoryHint: .isDirectory))
    }

    @discardableResult
    func write(_ data: Data, as name: String) throws -> URL {
        let file = url.appending(path: name, directoryHint: .notDirectory)
        try data.write(to: file)
        return file
    }

    /// Writes the pictures as `image-1.jpg`, `image-2.jpg`, … and returns their files.
    func writeImages(_ images: [Data]) throws -> [URL] {
        try images.enumerated().map { try write($1, as: "image-\($0 + 1).jpg") }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// The part of a request that both subscription tools share: where it runs, with what environment, and what its failure means.
struct ToolRequest {
    /// The time limit of a request, as for a server.
    static let timeLimit: Duration = .seconds(600)

    let kind: AIProviderKind
    let executable: URL
    let runner: any CommandRunner

    /// Makes the folder of one request, runs `body` and removes the folder again, however `body` ends.
    func withDirectory<Result>(_ body: (RequestDirectory) async throws -> Result) async throws -> Result {
        let directory = try RequestDirectory.create()
        defer { directory.remove() }
        return try await body(directory)
    }

    /// Runs the tool in `directory`. A tool that cannot be started is a tool that is not there; more output than the cap is an answer
    /// that cannot be used.
    func run(_ arguments: [String], in directory: RequestDirectory, input: Data) async throws -> CommandResult {
        do {
            return try await runner.run(
                executable, arguments: arguments, workingDirectory: directory.url, environment: Self.environment(for: executable),
                input: input, timeLimit: Self.timeLimit)
        } catch CommandError.launchFailed {
            throw AIError.toolNotFound(kind)
        } catch CommandError.outputTooLarge {
            throw AIError.badAnswer
        }
    }

    /// The environment a tool gets: built here, never inherited, so that no API key set in the environment can change who pays.
    /// The tool's own folder comes first on the path, because a tool installed with npm is a script that needs the `node` next to it.
    static func environment(for executable: URL) -> [String: String] {
        let folders = [executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        return [
            "HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
            "LANG": "en_US.UTF-8", "PATH": folders.joined(separator: ":"),
        ]
    }

    /// What the failed tool said: `message` when it gave one, otherwise the last line it wrote to standard error.
    func failure(of result: CommandResult, message: String?) -> AIError {
        let said = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = said?.isEmpty == false ? said : Self.lastLine(of: result.standardError)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = text?.lowercased() ?? ""
        if ["usage limit", "rate limit", "quota"].contains(where: lowercased.contains) { return .rateLimited }
        if lowercased.contains("authentication required") || lowercased.contains("not logged in")
            || (lowercased.contains("login") && lowercased.contains("required")) {
            return .notSignedIn(kind)
        }
        return .toolFailed(kind, message: text.flatMap { $0.isEmpty ? nil : String($0.prefix(300)) })
    }

    static func lastLine(of data: Data) -> String? {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            .last(where: { !$0.allSatisfy(\.isWhitespace) }).map(String.init)
    }

    static func firstLine(of data: Data) -> String? {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            .first(where: { !$0.allSatisfy(\.isWhitespace) }).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The lines of a tool's standard output that are JSON objects; any other line is skipped.
    static func jsonObjects(in data: Data) -> [[String: Any]] {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }
}
