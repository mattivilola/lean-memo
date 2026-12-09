// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization
@testable import LeanMemoCore

/// A local stand-in for Polar: answers every request from a closure and records it. Nothing here opens a connection.
final class FakeHTTPClient: HTTPClient {
    typealias Responder = @Sendable (URLRequest) async throws -> (status: Int, body: Data)

    private let responder: Responder
    private let recorded = Mutex<[URLRequest]>([])

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    convenience init(status: Int, body: String = "{}") {
        self.init { _ in (status, Data(body.utf8)) }
    }

    convenience init(error: any Error) {
        self.init { _ in throw error }
    }

    var requests: [URLRequest] { recorded.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recorded.withLock { $0.append(request) }
        let (status, body) = try await responder(request)
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw HTTPClientError.invalidResponse
        }
        return (body, response)
    }

    func send(_ request: URLRequest, to endpoint: AIEndpoint) async throws -> (Data, HTTPURLResponse) {
        try await send(request)
    }
}

final class InMemoryLicenseStore: LicenseStore {
    private struct State {
        var license: StoredLicense?
        var accesses = 0
    }

    private let state: Mutex<State>
    private let loadError: LicenseStoreError?

    init(_ license: StoredLicense? = nil, loadError: LicenseStoreError? = nil) {
        state = Mutex(State(license: license))
        self.loadError = loadError
    }

    var license: StoredLicense? { state.withLock { $0.license } }
    var accesses: Int { state.withLock { $0.accesses } }

    func load() throws -> StoredLicense? {
        try state.withLock { state in
            state.accesses += 1
            if let loadError { throw loadError }
            return state.license
        }
    }

    func save(_ license: StoredLicense) throws {
        state.withLock { state in
            state.accesses += 1
            state.license = license
        }
    }

    func remove() throws {
        state.withLock { state in
            state.accesses += 1
            state.license = nil
        }
    }
}

/// A key pair made only for tests. It signs nothing real and is not the production key.
enum LicenseFixture {
    static let publicKey = "WBRI3888wOq+ebh2nW0I18LB8ZP6u5PBeRPBCLVH6CQ="

    /// Made by the signing tool with the test-only key whose public half is above. The tool's own tests verify the same file.
    static let file = """
        {
          "payload" : "eyJlbWFpbCI6ImZpeHR1cmVAZXhhbXBsZS5jb20iLCJpc3N1ZWRfYXQiOiIyMDI2LTEyLTA4VDE1OjU0OjE3WiIsImxpY2Vuc2VJZCI6IkxNLUZJWFRVUkUiLCJtYWpvcl92ZXJzaW9uIjoxLCJub3RlIjoiVGVzdCBmaXh0dXJlIiwicHJvZHVjdCI6ImxlYW4tbWVtbyJ9",
          "signature" : "fASZu6P4bTZULfqgaNKAx8DNvGDiuBxGiX+1WyUR7LV\\/VEevEQRVSmPte7\\/jTyIMea6FAdVFIDTI5RdIevEzDg=="
        }
        """

    static var data: Data { Data(file.utf8) }
}
