// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct LicenseFileTests {
    private let issuedAt = Date(timeIntervalSince1970: 1_796_738_400)

    private func verifier() throws -> LicenseFile {
        try #require(LicenseFile(publicKeyBase64: LicenseFixture.publicKey))
    }

    /// Signs the way the signing tool does, with a key made in memory.
    private func signed(_ key: Curve25519.Signing.PrivateKey, product: String = "lean-memo", majorVersion: Int = 1) throws -> Data {
        let payload: [String: Any] = [
            "licenseId": "LM-1", "email": "a@b.c", "product": product, "major_version": majorVersion,
            "issued_at": "2026-12-08T14:00:00Z", "note": "Reason"
        ]
        let bytes = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return try envelope(payload: bytes, signature: key.signature(for: bytes))
    }

    private func envelope(payload: Data, signature: Data) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["payload": payload.base64EncodedString(), "signature": signature.base64EncodedString()])
    }

    @Test func verifiesTheSharedFixture() throws {
        let details = try verifier().verify(LicenseFixture.data)
        #expect(details == LicenseFile.Details(licenseID: "LM-FIXTURE", email: "fixture@example.com",
                                               issuedAt: Date(timeIntervalSince1970: 1_796_745_257), note: "Test fixture"))
    }

    @Test func verifiesAFileSignedWithAnotherKey() throws {
        let key = Curve25519.Signing.PrivateKey()
        let details = try LicenseFile(publicKey: key.publicKey).verify(signed(key))
        #expect(details.licenseID == "LM-1")
        #expect(details.email == "a@b.c")
        #expect(details.issuedAt == issuedAt)
        #expect(details.note == "Reason")
    }

    @Test func rejectsATamperedPayload() throws {
        let key = Curve25519.Signing.PrivateKey()
        let genuine = try signed(key)
        let genuineEnvelope = try #require(JSONSerialization.jsonObject(with: genuine) as? [String: String])
        let forgedPayload = try JSONSerialization.data(withJSONObject: [
            "licenseId": "LM-2", "email": "x@y.z", "product": "lean-memo", "major_version": 1, "issued_at": "2026-12-08T14:00:00Z"
        ], options: [.sortedKeys])
        let signature = try #require(Data(base64Encoded: genuineEnvelope["signature"] ?? ""))
        let forged = try envelope(payload: forgedPayload, signature: signature)
        #expect(throws: LicenseFileError.self) { try LicenseFile(publicKey: key.publicKey).verify(forged) }
    }

    @Test func rejectsAFileSignedWithTheWrongKey() throws {
        let file = try signed(Curve25519.Signing.PrivateKey())
        #expect(throws: LicenseFileError.self) { try LicenseFile(publicKey: Curve25519.Signing.PrivateKey().publicKey).verify(file) }
        #expect(throws: LicenseFileError.self) { try LicenseFile.production.verify(file) }
    }

    @Test func rejectsAnotherProduct() throws {
        let key = Curve25519.Signing.PrivateKey()
        let file = try signed(key, product: "other-app")
        #expect(throws: LicenseFileError.self) { try LicenseFile(publicKey: key.publicKey).verify(file) }
    }

    @Test func rejectsAnotherMajorVersion() throws {
        let key = Curve25519.Signing.PrivateKey()
        let file = try signed(key, majorVersion: 2)
        #expect(throws: LicenseFileError.self) { try LicenseFile(publicKey: key.publicKey).verify(file) }
    }

    @Test func rejectsGarbage() throws {
        let verifier = try verifier()
        for contents in ["", "garbage", "{}", #"{"payload":"!!","signature":"!!"}"#, #"{"payload":"e30=","signature":"e30="}"#] {
            #expect(throws: LicenseFileError.self) { try verifier.verify(Data(contents.utf8)) }
        }
    }

    @Test func rejectsAnOversizedFile() throws {
        let padding = String(repeating: " ", count: LicenseFile.maximumSize)
        #expect(throws: LicenseFileError.self) { try verifier().verify(Data((LicenseFixture.file + padding).utf8)) }
    }

    @Test func theProductionKeyIsAValidEd25519Key() {
        #expect(LicenseFile(publicKeyBase64: LicenseFile.productionPublicKey) != nil)
        #expect(LicenseFile(publicKeyBase64: "not a key") == nil)
    }
}
