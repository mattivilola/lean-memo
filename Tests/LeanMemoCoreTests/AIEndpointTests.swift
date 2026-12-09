// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct AIEndpointTests {
    @Test func theDefaultAddressIsOpenAI() throws {
        let endpoint = try #require(AIEndpoint(address: AIEndpoint.defaultAddress))
        #expect(AIEndpoint.defaultAddress == "https://api.openai.com/v1")
        #expect(endpoint.host == "api.openai.com")
        #expect(!endpoint.isLocal)
        #expect(endpoint.chatCompletionsURL.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(endpoint.modelsURL.absoluteString == "https://api.openai.com/v1/models")
    }

    @Test(arguments: ["https://api.openai.com/v1", "https://api.openai.com/v1/", "  https://api.openai.com/v1//  ", "HTTPS://API.OPENAI.COM/v1"])
    func aTrailingSlashAndSpacesDoNotMatter(address: String) throws {
        let endpoint = try #require(AIEndpoint(address: address))
        #expect(endpoint.host == "api.openai.com")
        #expect(endpoint.chatCompletionsURL.path == "/v1/chat/completions")
        #expect(endpoint.modelsURL.path == "/v1/models")
    }

    @Test func anAddressWithoutAPathGetsTheApiPathsAtTheRoot() throws {
        let endpoint = try #require(AIEndpoint(address: "http://localhost:11434"))
        #expect(endpoint.chatCompletionsURL.absoluteString == "http://localhost:11434/chat/completions")
        #expect(endpoint.modelsURL.absoluteString == "http://localhost:11434/models")
    }

    @Test(arguments: ["http://localhost:1234/v1", "http://127.0.0.1:11434/v1", "http://[::1]:8080/v1", "https://localhost/v1"])
    func loopbackAddressesAreLocalAndMayUseHTTP(address: String) throws {
        let endpoint = try #require(AIEndpoint(address: address))
        #expect(endpoint.isLocal)
    }

    @Test func theHostOfAnIPv6AddressHasNoBrackets() throws {
        let endpoint = try #require(AIEndpoint(address: "http://[::1]:8080/v1"))
        #expect(endpoint.host == "::1")
        #expect(endpoint.allows(URL(string: "http://[::1]:8080/v1/models")))
    }

    @Test(arguments: [
        "http://api.openai.com/v1", "http://192.168.1.20:11434/v1", "http://my-mac.local/v1", "http://localhost.evil.example/v1",
        "ftp://localhost/v1", "file:///tmp/x", "api.openai.com/v1", "localhost:11434", "", "   ", "https://", "https://user:secret@api.openai.com/v1",
        "https://api.openai.com/v1?key=1", "https://api.openai.com/v1#x",
    ])
    func otherAddressesAreRefused(address: String) {
        #expect(AIEndpoint(address: address) == nil)
    }

    @Test func aRemoteAddressOnAPrivateNetworkIsNotLocal() throws {
        let endpoint = try #require(AIEndpoint(address: "https://192.168.1.20:11434/v1"))
        #expect(!endpoint.isLocal)
    }

    @Test func allowsOnlyTheSameSchemeHostAndPort() throws {
        let endpoint = try #require(AIEndpoint(address: "https://llm.example.com/v1"))
        #expect(endpoint.allows(URL(string: "https://llm.example.com/v1/models")))
        #expect(endpoint.allows(URL(string: "HTTPS://LLM.EXAMPLE.COM:443/other")))
        for refused in ["https://other.example.com/v1/models", "http://llm.example.com/v1/models", "https://llm.example.com:8443/v1/models",
                        "https://llm.example.com.evil.example/v1", "https://evil.example/llm.example.com"] {
            #expect(!endpoint.allows(URL(string: refused)), "\(refused)")
        }
        #expect(!endpoint.allows(nil))
    }

    @Test func aPortIsPartOfTheEndpoint() throws {
        let endpoint = try #require(AIEndpoint(address: "http://localhost:11434/v1"))
        #expect(endpoint.allows(URL(string: "http://localhost:11434/v1/models")))
        #expect(!endpoint.allows(URL(string: "http://localhost:80/v1/models")))
        #expect(!endpoint.allows(URL(string: "http://localhost/v1/models")))
    }
}
