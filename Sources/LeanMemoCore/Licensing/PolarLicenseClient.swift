// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum LicenseError: Error, Equatable, Sendable {
    /// Polar does not know the key (or it is malformed).
    case keyNotFound
    /// Polar refused the activation: the key is used on all its Macs or it was revoked. Polar does not say which.
    case activationRefused
    /// Polar no longer grants this licence: it was revoked or disabled.
    case notGranted
    /// There was no connection, or Polar did not answer in time.
    case offline
    /// Any other answer. The status is 200 when the body could not be understood.
    case unexpected(status: Int)
}

/// Polar's customer-portal licence-key endpoints. They need no token and are safe in a public client.
public struct PolarLicenseClient: Sendable {
    public static let organizationID = "2e10b087-ae96-4051-8dfe-6d105f2ec67a"
    static let apiVersion = "2026-10"
    static let activatePath = "/v1/customer-portal/license-keys/activate"
    static let validatePath = "/v1/customer-portal/license-keys/validate"
    private static let conditions = Conditions(majorVersion: 1)

    private let http: any HTTPClient

    public init(http: any HTTPClient) {
        self.http = http
    }

    /// Activates the key on this Mac and returns the activation id Polar assigned.
    public func activate(key: String, label: String) async throws -> String {
        let body = ActivateBody(key: key, organizationID: Self.organizationID, label: label, conditions: Self.conditions)
        let (data, status) = try await post(Self.activatePath, body)
        switch status {
        case 200:
            guard let activation = try? JSONDecoder().decode(ActivationResponse.self, from: data), !activation.id.isEmpty else {
                throw LicenseError.unexpected(status: 200)
            }
            return activation.id
        case 403: throw LicenseError.activationRefused
        case 404, 422: throw LicenseError.keyNotFound
        default: throw LicenseError.unexpected(status: status)
        }
    }

    /// Returns normally when Polar still grants the licence and throws `LicenseError.notGranted` when it does not.
    public func validate(key: String, activationID: String) async throws {
        let body = ValidateBody(key: key, organizationID: Self.organizationID, activationID: activationID, conditions: Self.conditions)
        let (data, status) = try await post(Self.validatePath, body)
        switch status {
        case 200:
            guard let validation = try? JSONDecoder().decode(ValidationResponse.self, from: data) else {
                throw LicenseError.unexpected(status: 200)
            }
            guard validation.status == "granted" else { throw LicenseError.notGranted }
        case 404: throw LicenseError.notGranted
        default: throw LicenseError.unexpected(status: status)
        }
    }

    private func post(_ path: String, _ body: some Encodable) async throws -> (Data, Int) {
        guard let url = NetworkDestination.polarLicensing.url(path: path) else { throw HTTPClientError.invalidRequest }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Self.apiVersion, forHTTPHeaderField: "Polar-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        do {
            let (data, response) = try await http.send(request)
            return (data, response.statusCode)
        } catch is URLError {
            throw LicenseError.offline
        }
    }

    private struct Conditions: Encodable {
        let majorVersion: Int
        enum CodingKeys: String, CodingKey { case majorVersion = "major_version" }
    }

    private struct ActivateBody: Encodable {
        let key: String
        let organizationID: String
        let label: String
        let conditions: Conditions
        enum CodingKeys: String, CodingKey { case key, label, conditions, organizationID = "organization_id" }
    }

    private struct ValidateBody: Encodable {
        let key: String
        let organizationID: String
        let activationID: String
        let conditions: Conditions
        enum CodingKeys: String, CodingKey {
            case key, conditions
            case organizationID = "organization_id"
            case activationID = "activation_id"
        }
    }

    private struct ActivationResponse: Decodable {
        let id: String
    }

    private struct ValidationResponse: Decodable {
        let status: String
    }
}
