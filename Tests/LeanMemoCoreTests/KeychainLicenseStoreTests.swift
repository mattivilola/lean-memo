// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

/// Touches the real login keychain, so it runs only when asked: `LEANMEMO_KEYCHAIN_TESTS=1 swift test`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LEANMEMO_KEYCHAIN_TESTS"] == "1"))
struct KeychainLicenseStoreTests {
    @Test func writesReadsReplacesAndDeletesAnItem() throws {
        let store = KeychainLicenseStore(service: "com.mattivilola.leanmemo.licence.tests.\(UUID().uuidString)")
        defer { try? store.remove() }
        #expect(try store.load() == nil)

        let polar = StoredLicense.polar(key: "LMEMO-TEST-KEY", activationID: "act-1", activatedAt: date())
        try store.save(polar)
        #expect(try store.load() == polar)

        let file = StoredLicense.file(LicenseFixture.data)
        try store.save(file)
        #expect(try store.load() == file)

        try store.remove()
        #expect(try store.load() == nil)
        try store.remove()
    }

    @Test func productionServiceNameIsFixed() {
        #expect(KeychainLicenseStore.service == "com.mattivilola.leanmemo.licence")
    }
}
