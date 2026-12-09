// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The three ways to connect an AI: a server that speaks the OpenAI protocol, or the subscription the person already pays for,
/// through the vendor's own command-line tool that they installed and signed in to.
public enum AIProviderKind: String, CaseIterable, Sendable {
    /// An OpenAI-compatible address with an API key, or a server on this Mac.
    case server
    /// A ChatGPT plan, through OpenAI's `codex`.
    case codex
    /// A Google plan, through Google's Antigravity CLI, `agy`.
    case antigravity

    public var isSubscription: Bool { self != .server }

    /// The tool's name as the person knows it. Empty for `server`.
    public var toolName: String {
        switch self {
        case .server: ""
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    /// The company whose service the tool talks to. Empty for `server`.
    public var vendor: String {
        switch self {
        case .server: ""
        case .codex: "OpenAI"
        case .antigravity: "Google"
        }
    }

    /// The account the plan belongs to: `ChatGPT`, `Google`. Empty for `server`.
    public var account: String {
        switch self {
        case .server: ""
        case .codex: "ChatGPT"
        case .antigravity: "Google"
        }
    }

    /// The program's file name, which is also what the person types in Terminal. Empty for `server`.
    public var command: String {
        switch self {
        case .server: ""
        case .codex: "codex"
        case .antigravity: "agy"
        }
    }

    /// What the person types in Terminal to sign in. Empty for `server`.
    public var signInCommand: String {
        switch self {
        case .server: ""
        case .codex: "codex login"
        case .antigravity: "agy"
        }
    }

    /// Where the tool's own instructions for installing it are. Nil for `server`.
    public var installURL: URL? {
        switch self {
        case .server: nil
        case .codex: URL(string: "https://developers.openai.com/codex/cli")
        case .antigravity: URL(string: "https://antigravity.google/docs/cli/")
        }
    }

    /// Where a subscription's text goes, as results show it: `OpenAI (Codex)`. Empty for `server`.
    public var sourceHost: String { isSubscription ? "\(vendor) (\(toolName))" : "" }
}

/// Whether a subscription tool is signed in to the person's account.
public enum ToolSignIn: Equatable, Sendable {
    /// Signed in, with the tool's own words for how when it printed any.
    case signedIn(String?)
    case notSignedIn
}
