// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The only code in the app that creates a `URLSession`. It sends HTTPS requests to hosts in `NetworkDestination` and
/// to no one else, follows no redirect to another host, and keeps no cookies, cache or credentials.
public final class AllowListedHTTPClient: HTTPClient {
    static let timeout: TimeInterval = 15

    private let session: URLSession

    public convenience init() {
        self.init(protocolClasses: nil)
    }

    /// Tests pass `URLProtocol` stubs so no connection is made.
    init(protocolClasses: [AnyClass]?) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        session = URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard NetworkDestination.allows(request.url) else { throw HTTPClientError.invalidRequest }
        var request = request
        request.timeoutInterval = Self.timeout
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw HTTPClientError.invalidResponse }
        return (data, response)
    }
}

/// A refused redirect makes the session deliver the redirect response itself, so the caller sees a 3xx status.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        NetworkDestination.allows(request.url) ? request : nil
    }
}
