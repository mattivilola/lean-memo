// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing
@testable import LeanMemoCore

@Suite struct AIProviderKindTests {
    @Test func onlyCodexAndAntigravityAreSubscriptions() {
        #expect(AIProviderKind.allCases == [.server, .codex, .antigravity])
        #expect(AIProviderKind.allCases.filter(\.isSubscription) == [.codex, .antigravity])
    }

    @Test func eachSubscriptionHasItsToolsNamesAndCommands() {
        #expect(AIProviderKind.codex.toolName == "Codex")
        #expect(AIProviderKind.codex.vendor == "OpenAI")
        #expect(AIProviderKind.codex.account == "ChatGPT")
        #expect(AIProviderKind.codex.command == "codex")
        #expect(AIProviderKind.codex.signInCommand == "codex login")
        #expect(AIProviderKind.codex.sourceHost == "OpenAI (Codex)")
        #expect(AIProviderKind.antigravity.toolName == "Antigravity")
        #expect(AIProviderKind.antigravity.vendor == "Google")
        #expect(AIProviderKind.antigravity.account == "Google")
        #expect(AIProviderKind.antigravity.command == "agy")
        #expect(AIProviderKind.antigravity.signInCommand == "agy")
        #expect(AIProviderKind.antigravity.sourceHost == "Google (Antigravity)")
    }

    @Test func theServerKindHasNoTool() {
        let kind = AIProviderKind.server
        #expect(kind.toolName.isEmpty && kind.vendor.isEmpty && kind.account.isEmpty && kind.command.isEmpty)
        #expect(kind.signInCommand.isEmpty && kind.sourceHost.isEmpty)
        #expect(kind.installURL == nil)
    }

    @Test func theInstallPagesAreTheVendorsOwn() {
        #expect(AIProviderKind.codex.installURL?.absoluteString == "https://developers.openai.com/codex/cli")
        #expect(AIProviderKind.antigravity.installURL?.absoluteString == "https://antigravity.google/docs/cli/")
    }

    @Test func aSubscriptionsResultNamesTheModelOrTheToolAndNeverIsLocal() {
        #expect(AISource(subscription: .codex, model: "gpt-6-terra") == AISource(model: "gpt-6-terra", host: "OpenAI (Codex)", isLocal: false))
        #expect(AISource(subscription: .codex, model: "") == AISource(model: "Codex", host: "OpenAI (Codex)", isLocal: false))
        #expect(AISource(subscription: .antigravity, model: "") == AISource(model: "Antigravity", host: "Google (Antigravity)", isLocal: false))
    }

    @Test func theKindIsStoredByItsName() {
        #expect(AIProviderKind(rawValue: "codex") == .codex)
        #expect(AIProviderKind(rawValue: "antigravity") == .antigravity)
        #expect(AIProviderKind(rawValue: "server") == .server)
    }
}
