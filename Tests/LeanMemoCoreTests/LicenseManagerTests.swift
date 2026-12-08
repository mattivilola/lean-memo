// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

/// Lets a stub reach the manager it is wired into.
@MainActor private final class ManagerHolder {
    var manager: LicenseManager?
}

@MainActor @Suite struct LicenseManagerTests {
    private let activatedAt = date(-3_600)
    private let polarLicense: StoredLicense = .polar(key: "LMEMO-1234-5678-ABCD", activationID: "act-1", activatedAt: date(-3_600))
    private let polarStatus: LicenseManager.Status = .licensed(.polar(maskedKey: "LMEMO-…ABCD", activatedAt: date(-3_600)))
    private let fileStatus: LicenseManager.Status = .licensed(.file(licenseID: "LM-FIXTURE", email: "fixture@example.com"))

    private func manager(
        _ flavor: BuildFlavor = .official,
        store: InMemoryLicenseStore = InMemoryLicenseStore(),
        http: FakeHTTPClient = FakeHTTPClient(status: 500),
        deviceName: String = "Studio Mac"
    ) throws -> LicenseManager {
        LicenseManager(
            flavor: flavor,
            store: store,
            client: PolarLicenseClient(http: http),
            fileVerifier: try #require(LicenseFile(publicKeyBase64: LicenseFixture.publicKey)),
            deviceName: { deviceName },
            now: { date() }
        )
    }

    private func jsonBody(of request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func fixtureURL(in directory: URL, contents: Data = LicenseFixture.data) throws -> URL {
        let url = directory.appending(path: "customer.lmemolicense")
        try contents.write(to: url)
        return url
    }

    // MARK: Launch

    @Test func communityBuildNeverTouchesTheStoreOrTheNetwork() async throws {
        let store = InMemoryLicenseStore(polarLicense)
        let http = FakeHTTPClient(status: 200, body: #"{"id":"act","status":"granted"}"#)
        let manager = try manager(.community, store: store, http: http)
        #expect(manager.status == .community)
        try await manager.activate(key: "LMEMO-KEY")
        try await manager.check()
        try withTemporaryDirectory { try manager.importFile(at: fixtureURL(in: $0)) }
        #expect(manager.status == .community)
        #expect(store.accesses == 0)
        #expect(http.requests.isEmpty)
    }

    @Test func officialBuildWithoutALicenceIsUnlicensed() throws {
        let http = FakeHTTPClient(status: 500)
        let manager = try manager(http: http)
        #expect(manager.status == .unlicensed)
        #expect(http.requests.isEmpty)
    }

    @Test func officialBuildLoadsAStoredKeyWithoutANetworkCall() throws {
        let http = FakeHTTPClient(status: 500)
        let manager = try manager(store: InMemoryLicenseStore(polarLicense), http: http)
        #expect(manager.status == polarStatus)
        #expect(http.requests.isEmpty)
    }

    @Test func officialBuildLoadsAStoredFileWithoutANetworkCall() throws {
        let http = FakeHTTPClient(status: 500)
        let manager = try manager(store: InMemoryLicenseStore(.file(LicenseFixture.data)), http: http)
        #expect(manager.status == fileStatus)
        #expect(http.requests.isEmpty)
    }

    @Test func aStoredFileThatNoLongerVerifiesIsUnlicensed() throws {
        let tampered = Data(LicenseFixture.file.replacingOccurrences(of: "eyJlbWFpbCI6", with: "eyJlbWFpbCI7").utf8)
        let manager = try manager(store: InMemoryLicenseStore(.file(tampered)))
        #expect(manager.status == .unlicensed)
    }

    @Test func anUnreadableKeychainIsUnlicensed() throws {
        let manager = try manager(store: InMemoryLicenseStore(polarLicense, loadError: LicenseStoreError(status: -25_293)))
        #expect(manager.status == .unlicensed)
    }

    // MARK: Activate

    @Test func activatingStoresTheLicenceAndUnlocks() async throws {
        let store = InMemoryLicenseStore()
        let http = FakeHTTPClient(status: 200, body: #"{"id":"act-9"}"#)
        let manager = try manager(store: store, http: http)
        try await manager.activate(key: "  LMEMO-1234-5678-ABCD \n")
        #expect(manager.status == .licensed(.polar(maskedKey: "LMEMO-…ABCD", activatedAt: date())))
        #expect(store.license == .polar(key: "LMEMO-1234-5678-ABCD", activationID: "act-9", activatedAt: date()))
        let json = try jsonBody(of: http.requests.first)
        #expect(json["key"] as? String == "LMEMO-1234-5678-ABCD")
        #expect(json["label"] as? String == "Studio Mac")
    }

    @Test func activatingLabelsAnUnnamedMacAsMac() async throws {
        let http = FakeHTTPClient(status: 200, body: #"{"id":"act-9"}"#)
        try await manager(http: http, deviceName: "  ").activate(key: "LMEMO-KEY")
        let json = try jsonBody(of: http.requests.first)
        #expect(json["label"] as? String == "Mac")
    }

    @Test(arguments: [
        (404, LicenseError.keyNotFound), (422, .keyNotFound), (403, .activationRefused), (500, .unexpected(status: 500))
    ])
    func aFailedActivationChangesNothing(status: Int, expected: LicenseError) async throws {
        let store = InMemoryLicenseStore()
        let manager = try manager(store: store, http: FakeHTTPClient(status: status))
        await #expect(throws: expected) { try await manager.activate(key: "LMEMO-KEY") }
        #expect(manager.status == .unlicensed)
        #expect(store.license == nil)
    }

    @Test func activatingOfflineChangesNothing() async throws {
        let store = InMemoryLicenseStore()
        let manager = try manager(store: store, http: FakeHTTPClient(error: URLError(.notConnectedToInternet)))
        await #expect(throws: LicenseError.offline) { try await manager.activate(key: "LMEMO-KEY") }
        #expect(manager.status == .unlicensed)
        #expect(store.license == nil)
    }

    @Test func anEmptyKeyIsNotSent() async throws {
        let http = FakeHTTPClient(status: 200, body: #"{"id":"act"}"#)
        let manager = try manager(http: http)
        await #expect(throws: LicenseError.keyNotFound) { try await manager.activate(key: " \n ") }
        #expect(http.requests.isEmpty)
    }

    // MARK: Licence file

    @Test func importingAFileUnlocksWithoutANetworkCall() throws {
        let store = InMemoryLicenseStore()
        let http = FakeHTTPClient(status: 500)
        let manager = try manager(store: store, http: http)
        try withTemporaryDirectory { try manager.importFile(at: fixtureURL(in: $0)) }
        #expect(manager.status == fileStatus)
        #expect(store.license == .file(LicenseFixture.data))
        #expect(http.requests.isEmpty)
    }

    @Test func importingAnInvalidFileChangesNothing() throws {
        let store = InMemoryLicenseStore()
        let manager = try manager(store: store)
        try withTemporaryDirectory { directory in
            #expect(throws: LicenseFileError.self) { try manager.importFile(at: fixtureURL(in: directory, contents: Data("garbage".utf8))) }
            #expect(throws: LicenseFileError.self) { try manager.importFile(at: directory.appending(path: "missing.lmemolicense")) }
            let oversized = Data(repeating: 0x20, count: LicenseFile.maximumSize + 1)
            #expect(throws: LicenseFileError.self) { try manager.importFile(at: fixtureURL(in: directory, contents: oversized)) }
        }
        #expect(manager.status == .unlicensed)
        #expect(store.license == nil)
    }

    // MARK: Check

    @Test func checkKeepsAGrantedLicence() async throws {
        let store = InMemoryLicenseStore(polarLicense)
        let http = FakeHTTPClient(status: 200, body: #"{"status":"granted"}"#)
        let manager = try manager(store: store, http: http)
        try await manager.check()
        #expect(manager.status == polarStatus)
        #expect(store.license == polarLicense)
        let json = try jsonBody(of: http.requests.first)
        #expect(json["key"] as? String == "LMEMO-1234-5678-ABCD")
        #expect(json["activation_id"] as? String == "act-1")
    }

    @Test(arguments: [(404, ""), (200, #"{"status":"revoked"}"#), (200, #"{"status":"disabled"}"#)])
    func checkRemovesALicencePolarNoLongerGrants(status: Int, body: String) async throws {
        let store = InMemoryLicenseStore(polarLicense)
        let manager = try manager(store: store, http: FakeHTTPClient(status: status, body: body))
        try await manager.check()
        #expect(manager.status == .unlicensed)
        #expect(store.license == nil)
        #expect(manager.status.allowsRecording == false)
    }

    @Test func checkOfflineKeepsTheLicenceAndReportsTheError() async throws {
        let store = InMemoryLicenseStore(polarLicense)
        let manager = try manager(store: store, http: FakeHTTPClient(error: URLError(.timedOut)))
        await #expect(throws: LicenseError.offline) { try await manager.check() }
        #expect(manager.status == polarStatus)
        #expect(store.license == polarLicense)
    }

    @Test func checkWithAnUnexpectedAnswerKeepsTheLicenceAndReportsTheError() async throws {
        let store = InMemoryLicenseStore(polarLicense)
        let manager = try manager(store: store, http: FakeHTTPClient(status: 503))
        await #expect(throws: LicenseError.unexpected(status: 503)) { try await manager.check() }
        #expect(manager.status == polarStatus)
        #expect(store.license == polarLicense)
    }

    @Test func checkAppliesToAKeyLicenceOnly() async throws {
        let http = FakeHTTPClient(status: 404)
        for store in [InMemoryLicenseStore(), InMemoryLicenseStore(.file(LicenseFixture.data))] {
            let before = store.license
            let manager = try manager(store: store, http: http)
            let status = manager.status
            try await manager.check()
            #expect(manager.status == status)
            #expect(store.license == before)
        }
        #expect(http.requests.isEmpty)
    }

    @Test func checkLeavesALicenceThatWasReplacedWhilePolarWasAnswering() async throws {
        let store = InMemoryLicenseStore(polarLicense)
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try fixtureURL(in: directory)
        let holder = ManagerHolder()
        let http = FakeHTTPClient { _ in
            await MainActor.run { try? holder.manager?.importFile(at: file) }
            return (404, Data())
        }
        let manager = try manager(store: store, http: http)
        holder.manager = manager
        try await manager.check()
        #expect(manager.status == fileStatus)
        #expect(store.license == .file(LicenseFixture.data))
    }

    // MARK: Status

    @Test func onlyAnUnlicensedOfficialBuildCannotRecord() {
        #expect(LicenseManager.Status.community.allowsRecording)
        #expect(LicenseManager.Status.licensed(.file(licenseID: "id", email: "e")).allowsRecording)
        #expect(!LicenseManager.Status.unlicensed.allowsRecording)
    }

    @Test(arguments: [
        ("LMEMO-1234-5678-ABCD", "LMEMO-…ABCD"), ("0000-1111", "0000-…"),
        ("ABCDEFGH", "…EFGH"), ("ABCD", "…"), ("LM-AB", "LM-…"), ("", "…")
    ])
    func maskShowsThePrefixAndTheLastFourCharacters(key: String, masked: String) {
        #expect(LicenseManager.mask(key) == masked)
    }
}
