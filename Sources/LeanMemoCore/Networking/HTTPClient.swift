// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Sends a request to the AI server the person connected, and to no other host. A model answers slowly, so this waits longer.
    func send(_ request: URLRequest, to endpoint: AIEndpoint) async throws -> (Data, HTTPURLResponse)
}

public enum HTTPClientError: Error, Equatable, Sendable {
    /// The request is not HTTPS or not for a host in `NetworkDestination`, or not for the AI endpoint it was to be sent to.
    case invalidRequest
    case invalidResponse
}

public enum DownloadError: Error, Equatable, Sendable {
    /// The server answered with a status other than `200` or `206`.
    case unexpectedStatus(Int)
    /// The server answered a resumed download with a range that does not continue the partial file.
    case invalidRange
    /// The file is not the size it was announced to be.
    case wrongSize(expected: Int64, actual: Int64)
    case checksumMismatch
}
