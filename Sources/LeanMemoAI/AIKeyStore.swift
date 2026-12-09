// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Security

/// Where the API key is kept. It is per Mac and never goes into `UserDefaults`, a log or the recordings folder.
public protocol AIKeyStore: Sendable {
    func load() throws -> String?
    func save(_ key: String) throws
    func remove() throws
}

public struct AIKeyStoreError: Error, Equatable, Sendable {
    public let status: OSStatus
}

/// One generic-password item in the login keychain, holding the API key.
public struct KeychainAIKeyStore: AIKeyStore {
    public static let service = "com.mattivilola.leanmemo.ai"
    private static let account = "api-key"

    private let service: String

    /// Tests pass their own service name so they never touch a real key.
    public init(service: String = Self.service) {
        self.service = service
    }

    public func load() throws -> String? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw AIKeyStoreError(status: status) }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else { throw AIKeyStoreError(status: errSecDecode) }
        return key
    }

    public func save(_ key: String) throws {
        let data = Data(key.utf8)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw AIKeyStoreError(status: update) }
        var item = baseQuery
        item[kSecValueData] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw AIKeyStoreError(status: status) }
    }

    public func remove() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AIKeyStoreError(status: status) }
    }

    private var baseQuery: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: Self.account]
    }
}
