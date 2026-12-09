// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoAI

/// Touches the real login keychain, so it runs only when asked: `LEANMEMO_KEYCHAIN_TESTS=1 swift test`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LEANMEMO_KEYCHAIN_TESTS"] == "1"))
struct KeychainAIKeyStoreTests {
    @Test func writesReadsReplacesAndDeletesAnItem() throws {
        let store = KeychainAIKeyStore(service: "com.mattivilola.leanmemo.ai.tests.\(UUID().uuidString)")
        defer { try? store.remove() }
        #expect(try store.load() == nil)
        try store.save("sk-test-1")
        #expect(try store.load() == "sk-test-1")
        try store.save("sk-test-2")
        #expect(try store.load() == "sk-test-2")
        try store.remove()
        #expect(try store.load() == nil)
        try store.remove()
    }

    @Test func productionServiceNameIsFixed() {
        #expect(KeychainAIKeyStore.service == "com.mattivilola.leanmemo.ai")
    }
}
