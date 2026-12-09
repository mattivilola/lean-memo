// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// Uses a Google plan through the Antigravity CLI, `agy`, which the person installed and signed in to. Lean Memo starts the tool for
/// each request and never reads its credentials. Every tool is refused, except that a request with pictures lets it read its own folder.
public struct AntigravityProvider: LLMProvider {
    private let request: ToolRequest
    private let model: String

    public init(executable: URL, model: String, runner: any CommandRunner) {
        request = ToolRequest(kind: .antigravity, executable: executable, runner: runner)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func complete(system: String, user: String, images: [Data], schema: ResponseSchema) async throws -> Data {
        try await request.withDirectory { directory in
            let schemaFile = try directory.write(Data(schema.json.utf8), as: "schema.json")
            let pictures = try directory.writeImages(images)
            var arguments = [
                "--print=", "--input-format", "stream-json", "--output-format", "stream-json", "--json-schema", schemaFile.path,
                "--settings", try Self.settings(allowingToRead: pictures.isEmpty ? nil : directory.url.path), "--disable-slash-commands",
                "--print-timeout", "\(Int(ToolRequest.timeLimit.components.seconds))s",
            ]
            if !model.isEmpty { arguments += ["--model", model] }
            let result = try await request.run(arguments, in: directory, input: try Self.line(text: Self.text(system: system, user: user, pictures: pictures)))
            return try answer(in: result)
        }
    }

    /// The request's text. With pictures, the user's part ends with where the tool finds them: it reads them itself.
    private static func text(system: String, user: String, pictures: [URL]) -> String {
        guard !pictures.isEmpty else { return "\(system)\n\n\(user)" }
        let files = pictures.map { "@\($0.lastPathComponent)" }
        let names = files.count == 1 ? files[0] : files.dropLast().joined(separator: ", ") + " and " + files[files.count - 1]
        let sentence = files.count == 1 ? "The picture is in the file \(names)." : "The pictures are in the files \(names)."
        return "\(system)\n\n\(user)\n\n\(sentence) Do not mention the file or its path in your answer."
    }

    /// The one line of standard input: a user message in the tool's stream format.
    private static func line(text: String) throws -> Data {
        let message: [String: Any] = ["event": "user", "message": ["content": text]]
        return try JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) + Data("\n".utf8)
    }

    /// Without a folder to read, every tool is refused. With one, the tool may read that folder and nothing else.
    private static func settings(allowingToRead folder: String?) throws -> String {
        var settings: [String: Any] = ["agentMode": "", "toolPermission": "strict"]
        if let folder {
            settings["toolPermission"] = "request-review"
            settings["permissions"] = [
                "allow": ["read_file(\(folder))"],
                "deny": ["command(*)", "write_file(*)", "read_url(*)", "execute_url(*)", "download_url(*)", "mcp(*)"],
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// The JSON the schema asked for, from the last `result` event on standard output.
    private func answer(in result: CommandResult) throws -> Data {
        let events = ToolRequest.jsonObjects(in: result.standardOutput)
        guard let outcome = events.last(where: { $0["event"] as? String == "result" })?["result"] as? [String: Any] else {
            throw result.exitCode == 0 ? AIError.badAnswer : request.failure(of: result, message: nil)
        }
        guard outcome["status"] as? String == "SUCCESS", result.exitCode == 0 else {
            throw request.failure(of: result, message: outcome["error"] as? String)
        }
        // A permission the tool was refused ends in success without an answer.
        guard let structured = outcome["structured_output"], JSONSerialization.isValidJSONObject(structured),
              let data = try? JSONSerialization.data(withJSONObject: structured)
        else { throw AIError.badAnswer }
        return data
    }
}
