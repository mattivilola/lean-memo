// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation

public struct LicenseFileError: Error, Equatable, Sendable {
    public init() {}
}

/// Verifies offline licence files (`.lmemolicense`), which ILO Applications signs by hand for customers without a key.
///
/// A file is JSON with two base64 fields: `payload` (the signed JSON bytes) and `signature` (Ed25519 over those exact bytes).
/// Verification is fully offline.
public struct LicenseFile: Sendable {
    /// What a valid file says about its holder.
    public struct Details: Equatable, Sendable {
        public let licenseID: String
        public let email: String
        public let issuedAt: Date
        public let note: String?
    }

    /// The public half of the key that signs official licence files, as raw bytes in base64.
    public static let productionPublicKey = "4r97OJP7nxf94AV0kZ4XnjSl5VbNS+2YXfAGCFLc664="
    /// Licence files are a few hundred bytes; anything larger is not one.
    public static let maximumSize = 16 * 1_024

    static let product = "lean-memo"
    static let majorVersion = 1

    public static let production: LicenseFile = {
        guard let file = LicenseFile(publicKeyBase64: productionPublicKey) else {
            preconditionFailure("The built-in licence public key is not a valid Ed25519 key.")
        }
        return file
    }()

    private let publicKey: Curve25519.Signing.PublicKey

    public init(publicKey: Curve25519.Signing.PublicKey) {
        self.publicKey = publicKey
    }

    public init?(publicKeyBase64: String) {
        guard let raw = Data(base64Encoded: publicKeyBase64), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
            return nil
        }
        self.init(publicKey: key)
    }

    /// Valid means: the signature verifies over the exact payload bytes, the product is Lean Memo and the major version is 1.
    public func verify(_ contents: Data) throws(LicenseFileError) -> Details {
        guard contents.count <= Self.maximumSize,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: contents),
              let payloadBytes = Data(base64Encoded: envelope.payload),
              let signature = Data(base64Encoded: envelope.signature),
              publicKey.isValidSignature(signature, for: payloadBytes)
        else { throw LicenseFileError() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(Payload.self, from: payloadBytes),
              payload.product == Self.product, payload.majorVersion == Self.majorVersion
        else { throw LicenseFileError() }
        return Details(licenseID: payload.licenseID, email: payload.email, issuedAt: payload.issuedAt, note: payload.note)
    }

    private struct Envelope: Decodable {
        let payload: String
        let signature: String
    }

    private struct Payload: Decodable {
        let licenseID: String
        let email: String
        let product: String
        let majorVersion: Int
        let issuedAt: Date
        let note: String?

        enum CodingKeys: String, CodingKey {
            case email, product, note
            case licenseID = "licenseId"
            case majorVersion = "major_version"
            case issuedAt = "issued_at"
        }
    }
}
