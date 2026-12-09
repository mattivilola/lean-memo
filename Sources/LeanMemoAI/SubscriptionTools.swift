// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore

/// What is known about an installed subscription tool.
public struct ToolReport: Equatable, Sendable {
    public var executable: URL
    /// What the tool printed for `--version`, or nil when it did not say.
    public var version: String?
    public var signIn: ToolSignIn

    public init(executable: URL, version: String?, signIn: ToolSignIn) {
        self.executable = executable
        self.version = version
        self.signIn = signIn
    }
}

/// Finds the subscription tools, asks them whether they are signed in, and makes the providers that use them. Asking costs the
/// person's plan nothing: only a request does.
public struct SubscriptionTools: Sendable {
    /// How long asking a tool for its version or its sign-in may take.
    static let probeTimeLimit: Duration = .seconds(30)

    private let runner: any CommandRunner
    private let locator: ToolLocator

    public init(runner: any CommandRunner = ProcessCommandRunner(), locator: ToolLocator = ToolLocator()) {
        self.runner = runner
        self.locator = locator
    }

    /// The tool's version and sign-in, or nil when the tool is not found.
    public func inspect(_ kind: AIProviderKind, chosenPath: String?) async -> ToolReport? {
        guard let executable = locator.locate(kind, chosenPath: chosenPath) else { return nil }
        let version = await probe(executable, ["--version"]).flatMap { ToolRequest.firstLine(of: $0.standardOutput) }
        return ToolReport(executable: executable, version: version, signIn: await signIn(kind, executable))
    }

    /// The provider that sends requests through the tool. The tool is looked for again at each request, because the person may have
    /// moved or removed it since; then the request fails with `AIError.toolNotFound`. Nil for the server kind.
    public func provider(for kind: AIProviderKind, chosenPath: String?, model: String) -> (any LLMProvider)? {
        guard kind.isSubscription else { return nil }
        guard let executable = locator.locate(kind, chosenPath: chosenPath) else { return MissingToolProvider(kind: kind) }
        return kind == .codex
            ? CodexProvider(executable: executable, model: model, runner: runner)
            : AntigravityProvider(executable: executable, model: model, runner: runner)
    }

    private func signIn(_ kind: AIProviderKind, _ executable: URL) async -> ToolSignIn {
        switch kind {
        case .codex:
            guard let result = await probe(executable, ["login", "status"]) else { return .notSignedIn }
            // The tool prints the way it is signed in on one of its two outputs.
            return .signedIn(ToolRequest.firstLine(of: result.standardOutput) ?? ToolRequest.firstLine(of: result.standardError))
        case .antigravity:
            guard let result = await probe(executable, ["usage", "--json"]),
                  let usage = ToolRequest.jsonObjects(in: result.standardOutput).first, usage["status"] as? String == "SUCCESS"
            else { return .notSignedIn }
            return .signedIn(nil)
        case .server:
            return .notSignedIn
        }
    }

    /// Runs the tool with `arguments` and returns what it printed, or nil when it could not be run or did not exit with 0.
    private func probe(_ executable: URL, _ arguments: [String]) async -> CommandResult? {
        guard let result = try? await runner.run(
            executable, arguments: arguments, workingDirectory: FileManager.default.temporaryDirectory,
            environment: ToolRequest.environment(for: executable), input: nil, timeLimit: Self.probeTimeLimit),
            result.exitCode == 0
        else { return nil }
        return result
    }
}

/// The provider for a tool that is no longer where it was found.
private struct MissingToolProvider: LLMProvider {
    let kind: AIProviderKind

    func complete(system: String, user: String, images: [Data], schema: ResponseSchema) async throws -> Data {
        throw AIError.toolNotFound(kind)
    }
}
