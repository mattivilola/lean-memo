// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// Uses a ChatGPT plan through OpenAI's `codex`, which the person installed and signed in to. Lean Memo starts the tool for each
/// request and never reads its credentials. The tool runs read-only in an empty folder of its own, without web search.
public struct CodexProvider: LLMProvider {
    private let request: ToolRequest
    private let model: String

    public init(executable: URL, model: String, runner: any CommandRunner) {
        request = ToolRequest(kind: .codex, executable: executable, runner: runner)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func complete(system: String, user: String, images: [Data], schema: ResponseSchema) async throws -> Data {
        try await request.withDirectory { directory in
            let schemaFile = try directory.write(Data(schema.json.utf8), as: "schema.json")
            let pictures = try directory.writeImages(images)
            let answerFile = directory.url.appending(path: "answer.json", directoryHint: .notDirectory)
            var arguments = [
                "exec", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only",
                "-c", "web_search=\"disabled\"", "--color", "never", "-C", directory.url.path,
            ]
            if !model.isEmpty { arguments += ["-m", model] }
            for picture in pictures { arguments += ["-i", picture.path] }
            arguments += ["--output-schema", schemaFile.path, "-o", answerFile.path, "--json", "-"]
            let result = try await request.run(arguments, in: directory, input: Data("\(system)\n\n\(user)".utf8))
            guard result.exitCode == 0 else {
                throw request.failure(of: result, message: Self.message(in: ToolRequest.jsonObjects(in: result.standardOutput)))
            }
            // Standard error carries warnings about approvals and servers even when the request worked, so it is not read here.
            guard let answer = try? Data(contentsOf: answerFile), !answer.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) else {
                throw AIError.badAnswer
            }
            return answer
        }
    }

    /// The `message` of the last `error` or `turn.failed` event that has one, at the top of the event or one level down.
    private static func message(in events: [[String: Any]]) -> String? {
        events.reversed().lazy
            .filter { ["error", "turn.failed"].contains($0["type"] as? String) }
            .compactMap(message(of:)).first
    }

    private static func message(of event: [String: Any]) -> String? {
        if let message = event["message"] as? String, !message.isEmpty { return message }
        return event.keys.sorted().lazy
            .compactMap { (event[$0] as? [String: Any])?["message"] as? String }
            .first(where: { !$0.isEmpty })
    }
}
