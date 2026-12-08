// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct PolarLicenseClientTests {
    private func body(of request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func activateSendsTheDocumentedRequest() async throws {
        let http = FakeHTTPClient(status: 200, body: #"{"id":"act-1","label":"Studio Mac"}"#)
        let id = try await PolarLicenseClient(http: http).activate(key: "LMEMO-KEY", label: "Studio Mac")
        #expect(id == "act-1")
        let request = try #require(http.requests.first)
        #expect(http.requests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.polar.sh/v1/customer-portal/license-keys/activate")
        #expect(request.value(forHTTPHeaderField: "Polar-Version") == "2026-10")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let json = try body(of: request)
        #expect(json["key"] as? String == "LMEMO-KEY")
        #expect(json["organization_id"] as? String == "2e10b087-ae96-4051-8dfe-6d105f2ec67a")
        #expect(json["label"] as? String == "Studio Mac")
        #expect((json["conditions"] as? [String: Int]) == ["major_version": 1])
        #expect(json.count == 4)
    }

    @Test func validateSendsTheDocumentedRequest() async throws {
        let http = FakeHTTPClient(status: 200, body: #"{"status":"granted"}"#)
        try await PolarLicenseClient(http: http).validate(key: "LMEMO-KEY", activationID: "act-1")
        let request = try #require(http.requests.first)
        #expect(http.requests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.polar.sh/v1/customer-portal/license-keys/validate")
        #expect(request.value(forHTTPHeaderField: "Polar-Version") == "2026-10")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let json = try body(of: request)
        #expect(json["key"] as? String == "LMEMO-KEY")
        #expect(json["organization_id"] as? String == "2e10b087-ae96-4051-8dfe-6d105f2ec67a")
        #expect(json["activation_id"] as? String == "act-1")
        #expect((json["conditions"] as? [String: Int]) == ["major_version": 1])
        #expect(json.count == 4)
    }

    @Test(arguments: [
        (403, LicenseError.activationRefused), (404, .keyNotFound), (422, .keyNotFound),
        (400, .unexpected(status: 400)), (429, .unexpected(status: 429)), (500, .unexpected(status: 500)), (302, .unexpected(status: 302))
    ])
    func activateMapsFailures(status: Int, expected: LicenseError) async {
        let client = PolarLicenseClient(http: FakeHTTPClient(status: status, body: #"{"error":"x","detail":"y"}"#))
        await #expect(throws: expected) { try await client.activate(key: "k", label: "Mac") }
    }

    @Test(arguments: ["", "not json", "{}", #"{"id":42}"#, #"{"id":""}"#])
    func activateRejectsAMalformedSuccess(body: String) async {
        let client = PolarLicenseClient(http: FakeHTTPClient(status: 200, body: body))
        await #expect(throws: LicenseError.unexpected(status: 200)) { try await client.activate(key: "k", label: "Mac") }
    }

    @Test func activateReportsAnOfflineMac() async {
        for code in [URLError.Code.notConnectedToInternet, .timedOut, .cannotFindHost, .networkConnectionLost] {
            let client = PolarLicenseClient(http: FakeHTTPClient(error: URLError(code)))
            await #expect(throws: LicenseError.offline) { try await client.activate(key: "k", label: "Mac") }
        }
    }

    @Test(arguments: [
        (404, LicenseError.notGranted), (403, .unexpected(status: 403)), (422, .unexpected(status: 422)), (500, .unexpected(status: 500))
    ])
    func validateMapsFailures(status: Int, expected: LicenseError) async {
        let client = PolarLicenseClient(http: FakeHTTPClient(status: status, body: #"{"error":"x","detail":"y"}"#))
        await #expect(throws: expected) { try await client.validate(key: "k", activationID: "a") }
    }

    @Test(arguments: ["revoked", "disabled", "anything-else"])
    func validateRefusesAStatusThatIsNotGranted(status: String) async {
        let client = PolarLicenseClient(http: FakeHTTPClient(status: 200, body: #"{"status":"\#(status)"}"#))
        await #expect(throws: LicenseError.notGranted) { try await client.validate(key: "k", activationID: "a") }
    }

    @Test(arguments: ["", "not json", "{}", #"{"status":7}"#])
    func validateRejectsAMalformedSuccess(body: String) async {
        let client = PolarLicenseClient(http: FakeHTTPClient(status: 200, body: body))
        await #expect(throws: LicenseError.unexpected(status: 200)) { try await client.validate(key: "k", activationID: "a") }
    }

    @Test func validateReportsAnOfflineMac() async {
        let client = PolarLicenseClient(http: FakeHTTPClient(error: URLError(.notConnectedToInternet)))
        await #expect(throws: LicenseError.offline) { try await client.validate(key: "k", activationID: "a") }
    }
}
