// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Security

/// The licence this Mac holds. It is per Mac and never goes into the recordings folder or `UserDefaults`.
public enum StoredLicense: Codable, Equatable, Sendable {
    /// A Polar key activated on this Mac.
    case polar(key: String, activationID: String, activatedAt: Date)
    /// An offline licence file, kept as received and verified again at every launch.
    case file(Data)
}

public protocol LicenseStore: Sendable {
    func load() throws -> StoredLicense?
    func save(_ license: StoredLicense) throws
    func remove() throws
}

public struct LicenseStoreError: Error, Equatable, Sendable {
    public let status: OSStatus
}

/// One generic-password item in the login keychain, holding the licence as JSON.
public struct KeychainLicenseStore: LicenseStore {
    public static let service = "com.mattivilola.leanmemo.licence"
    private static let account = "licence"

    private let service: String

    /// Tests pass their own service name so they never touch a real licence.
    public init(service: String = Self.service) {
        self.service = service
    }

    public func load() throws -> StoredLicense? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw LicenseStoreError(status: status) }
        guard let data = result as? Data else { throw LicenseStoreError(status: errSecDecode) }
        return try? Self.decoder.decode(StoredLicense.self, from: data)
    }

    public func save(_ license: StoredLicense) throws {
        let data = try Self.encoder.encode(license)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw LicenseStoreError(status: update) }
        var item = baseQuery
        item[kSecValueData] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw LicenseStoreError(status: status) }
    }

    public func remove() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LicenseStoreError(status: status) }
    }

    private var baseQuery: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: Self.account]
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
