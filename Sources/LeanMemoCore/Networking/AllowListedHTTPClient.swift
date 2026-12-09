// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation

/// The only code in the app that creates a `URLSession`. It sends HTTPS requests to hosts in `NetworkDestination` and
/// to the one AI endpoint the person connected, and to no one else, follows no redirect to another host, and keeps no cookies,
/// cache or credentials.
public final class AllowListedHTTPClient: HTTPClient {
    static let timeout: TimeInterval = 15
    /// A language model answers when it has finished, so an AI request may take this long from start to end.
    static let aiTimeout: TimeInterval = 600
    /// A download may take long; only a pause in the data counts against `timeout`.
    private static let downloadDuration: TimeInterval = 24 * 60 * 60

    private let session: URLSession
    private let aiSession: URLSession
    private let protocolClasses: [AnyClass]?

    public convenience init() {
        self.init(protocolClasses: nil)
    }

    /// Tests pass `URLProtocol` stubs so no connection is made.
    init(protocolClasses: [AnyClass]?) {
        self.protocolClasses = protocolClasses
        session = URLSession(configuration: Self.configuration(protocolClasses, resourceTimeout: Self.timeout), delegate: RedirectGuard(), delegateQueue: nil)
        aiSession = URLSession(
            configuration: Self.configuration(protocolClasses, requestTimeout: Self.aiTimeout, resourceTimeout: Self.aiTimeout), delegate: nil,
            delegateQueue: nil)
    }

    private static func configuration(
        _ protocolClasses: [AnyClass]?, requestTimeout: TimeInterval = timeout, resourceTimeout: TimeInterval
    ) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return configuration
    }

    deinit {
        session.finishTasksAndInvalidate()
        aiSession.finishTasksAndInvalidate()
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard NetworkDestination.allows(request.url) else { throw HTTPClientError.invalidRequest }
        var request = request
        request.timeoutInterval = Self.timeout
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw HTTPClientError.invalidResponse }
        return (data, response)
    }

    public func send(_ request: URLRequest, to endpoint: AIEndpoint) async throws -> (Data, HTTPURLResponse) {
        guard endpoint.allows(request.url) else { throw HTTPClientError.invalidRequest }
        var request = request
        request.timeoutInterval = Self.aiTimeout
        let (data, response) = try await aiSession.data(for: request, delegate: EndpointRedirectGuard(endpoint: endpoint))
        guard let response = response as? HTTPURLResponse else { throw HTTPClientError.invalidResponse }
        return (data, response)
    }

    /// Downloads `url` to `destination`. The data goes to `<destination>.part`, which a later call resumes with a range
    /// request, so a cancelled or interrupted download keeps what it has. Only a file of `expectedBytes` bytes with the
    /// given SHA-256 (lower-case hexadecimal) is moved to `destination`; anything else deletes the partial file and throws.
    /// `progress` receives the size of the partial file as it grows.
    public func download(
        _ url: URL, to destination: URL, expectedBytes: Int64, sha256: String, progress: @Sendable (Int64) -> Void
    ) async throws {
        guard NetworkDestination.allows(url) else { throw HTTPClientError.invalidRequest }
        let fileManager = FileManager.default
        let partial = destination.deletingLastPathComponent().appending(path: destination.lastPathComponent + ".part")
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        var offset = Self.size(of: partial)
        if offset > expectedBytes {
            try fileManager.removeItem(at: partial)
            offset = 0
        }
        progress(offset)
        if offset < expectedBytes {
            try await transfer(url, into: partial, from: offset, expectedBytes: expectedBytes, progress: progress)
        }
        try Self.verify(partial, expectedBytes: expectedBytes, sha256: sha256)
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: partial)
        } else {
            try fileManager.moveItem(at: partial, to: destination)
        }
    }

    private func transfer(
        _ url: URL, into partial: URL, from offset: Int64, expectedBytes: Int64, progress: @Sendable (Int64) -> Void
    ) async throws {
        let range = offset > 0 ? "bytes=\(offset)-" : nil
        let transfer = DownloadTransfer(partial: partial, offset: offset, expectedBytes: expectedBytes, range: range)
        let session = URLSession(
            configuration: Self.configuration(protocolClasses, resourceTimeout: Self.downloadDuration), delegate: transfer, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.timeout
        // A range cannot be applied to a compressed body.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            task.resume()
            for try await written in transfer.progress { progress(written) }
            try Task.checkCancellation()
        } onCancel: {
            transfer.stop()
            task.cancel()
        }
    }

    private static func size(of file: URL) -> Int64 {
        let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber
        return size?.int64Value ?? 0
    }

    /// Deletes `file` when it is not the file that was announced.
    private static func verify(_ file: URL, expectedBytes: Int64, sha256: String) throws {
        let actual = size(of: file)
        guard actual == expectedBytes else {
            try? FileManager.default.removeItem(at: file)
            throw DownloadError.wrongSize(expected: expectedBytes, actual: actual)
        }
        guard try digest(of: file) == sha256.lowercased() else {
            try? FileManager.default.removeItem(at: file)
            throw DownloadError.checksumMismatch
        }
    }

    private static func digest(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1_024 * 1_024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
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

/// Follows a redirect only within the AI endpoint, so a request with the person's API key never reaches another host.
private final class EndpointRedirectGuard: NSObject, URLSessionTaskDelegate {
    private let endpoint: AIEndpoint

    init(endpoint: AIEndpoint) {
        self.endpoint = endpoint
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        endpoint.allows(request.url) ? request : nil
    }
}
