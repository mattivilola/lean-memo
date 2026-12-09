// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization
import Testing
@testable import LeanMemoCore

/// Answers requests in-process so the client under test never opens a connection.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (StubURLProtocol) -> Void

    private static let handlers = Mutex<[String: Handler]>([:])
    private static let seen = Mutex<[URL]>([])

    static func register(path: String, _ handler: @escaping Handler) {
        handlers.withLock { $0[path] = handler }
    }

    static func requested(host: String) -> Bool {
        seen.withLock { $0.contains { $0.host() == host } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.seen.withLock { $0.append(url) }
        let handler = Self.handlers.withLock { $0[url.path] }
        handler?(self)
    }

    override func stopLoading() {}

    func respond(status: Int, body: String) {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    func respond(status: Int, headers: [String: String] = [:], data: Data) {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Delivered in pieces, as a real connection would.
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(start, offsetBy: 64 * 1_024, limitedBy: data.endIndex) ?? data.endIndex
            client?.urlProtocol(self, didLoad: data[start..<end])
            start = end
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    /// Answers with the headers and the first `data` bytes of a body, then waits for the load to be stopped.
    func respondAndStall(status: Int, headers: [String: String] = [:], data: Data) {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
    }

    func fail(with error: URLError.Code) {
        client?.urlProtocol(self, didFailWithError: URLError(error))
    }

    func redirect(to target: String) {
        guard let url = request.url, let location = URL(string: target),
              let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target])
        else { return }
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: location), redirectResponse: response)
        // A refused redirect leaves the 3xx response as the final answer, as it does on the wire.
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct NetworkingTests {
    private func request(_ string: String) throws -> URLRequest {
        URLRequest(url: try #require(URL(string: string)))
    }

    private let client = AllowListedHTTPClient(protocolClasses: [StubURLProtocol.self])

    @Test func theListHoldsExactlyPolarAndGitHub() {
        #expect(NetworkDestination.allCases == [.polarLicensing, .gitHub, .gitHubDownloads])
        #expect(NetworkDestination.gitHub.host == "github.com")
        #expect(NetworkDestination.gitHubDownloads.host == "release-assets.githubusercontent.com")
        #expect(NetworkDestination.polarLicensing.host == "api.polar.sh")
        #expect(NetworkDestination.polarLicensing.url(path: "/v1/x")?.absoluteString == "https://api.polar.sh/v1/x")
    }

    @Test func onlyTheOfficialBuildContactsPolarAndChecksForUpdates() {
        #expect(NetworkDestination.used(by: .official) == [.polarLicensing, .gitHub, .gitHubDownloads])
        #expect(NetworkDestination.used(by: .community) == [.gitHub, .gitHubDownloads])
        #expect(NetworkDestination.gitHub.uses(in: .official) == [.updates, .speechModel])
        #expect(NetworkDestination.gitHubDownloads.uses(in: .official) == [.updates, .speechModel])
        #expect(NetworkDestination.gitHub.uses(in: .community) == [.speechModel])
        #expect(NetworkDestination.polarLicensing.uses(in: .community).isEmpty)
    }

    @Test func allowsOnlyHTTPSOnAListedHost() throws {
        #expect(NetworkDestination.allows(URL(string: "https://api.polar.sh/v1/x")))
        #expect(NetworkDestination.allows(URL(string: "HTTPS://API.POLAR.SH/v1/x")))
        for refused in ["http://api.polar.sh/v1/x", "https://example.com", "https://api.polar.sh.evil.example/", "https://evil.example/api.polar.sh",
                        "https://user@evil.example/", "ftp://api.polar.sh/", "file:///etc/hosts"] {
            #expect(!NetworkDestination.allows(URL(string: refused)), "\(refused)")
        }
        #expect(!NetworkDestination.allows(nil))
    }

    @Test func sendsToAnAllowedHost() async throws {
        StubURLProtocol.register(path: "/stub/ok") { $0.respond(status: 200, body: "hello") }
        let (data, response) = try await client.send(request("https://api.polar.sh/stub/ok"))
        #expect(String(decoding: data, as: UTF8.self) == "hello")
        #expect(response.statusCode == 200)
    }

    @Test func refusesAHostThatIsNotListed() async throws {
        StubURLProtocol.register(path: "/stub/other-host") { $0.respond(status: 200, body: "no") }
        await #expect(throws: HTTPClientError.invalidRequest) { try await client.send(request("https://other-host.example/stub/other-host")) }
        #expect(!StubURLProtocol.requested(host: "other-host.example"))
    }

    @Test func refusesPlainHTTP() async throws {
        StubURLProtocol.register(path: "/stub/plain") { $0.respond(status: 200, body: "no") }
        await #expect(throws: HTTPClientError.invalidRequest) { try await client.send(request("http://api.polar.sh/stub/plain")) }
    }

    @Test func refusesARedirectToAnotherHost() async throws {
        StubURLProtocol.register(path: "/stub/redirect-away") { $0.redirect(to: "https://redirect-target.example/stub/landing") }
        StubURLProtocol.register(path: "/stub/landing") { $0.respond(status: 200, body: "landed") }
        let (_, response) = try await client.send(request("https://api.polar.sh/stub/redirect-away"))
        #expect(response.statusCode == 302)
        #expect(!StubURLProtocol.requested(host: "redirect-target.example"))
    }

    @Test func refusesARedirectToPlainHTTP() async throws {
        StubURLProtocol.register(path: "/stub/redirect-downgrade") { $0.redirect(to: "http://api.polar.sh/stub/downgraded") }
        StubURLProtocol.register(path: "/stub/downgraded") { $0.respond(status: 200, body: "downgraded") }
        let (data, response) = try await client.send(request("https://api.polar.sh/stub/redirect-downgrade"))
        #expect(response.statusCode == 302)
        #expect(String(decoding: data, as: UTF8.self) != "downgraded")
    }

    @Test func followsARedirectWithinTheAllowList() async throws {
        StubURLProtocol.register(path: "/stub/redirect-home") { $0.redirect(to: "https://api.polar.sh/stub/home") }
        StubURLProtocol.register(path: "/stub/home") { $0.respond(status: 200, body: "home") }
        let (data, response) = try await client.send(request("https://api.polar.sh/stub/redirect-home"))
        #expect(response.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self) == "home")
    }

    // MARK: AI endpoint

    private func endpoint(_ address: String) throws -> AIEndpoint {
        try #require(AIEndpoint(address: address))
    }

    @Test func sendsAnAIRequestToItsEndpointWithALongTimeout() async throws {
        let seen = Mutex<[(timeout: TimeInterval, authorization: String?)]>([])
        StubURLProtocol.register(path: "/stub-ai/v1/models") { stub in
            seen.withLock { $0.append((stub.request.timeoutInterval, stub.request.value(forHTTPHeaderField: "Authorization"))) }
            stub.respond(status: 200, body: "{}")
        }
        var request = try request("https://llm.example.com/stub-ai/v1/models")
        request.setValue("Bearer sk-test", forHTTPHeaderField: "Authorization")
        let (data, response) = try await client.send(request, to: endpoint("https://llm.example.com/stub-ai/v1"))
        #expect(response.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self) == "{}")
        #expect(seen.withLock { $0.map(\.timeout) } == [600])
        #expect(seen.withLock { $0.map(\.authorization) } == ["Bearer sk-test"])
        #expect(AllowListedHTTPClient.timeout == 15)
    }

    @Test func sendsToALoopbackEndpointOverHTTP() async throws {
        StubURLProtocol.register(path: "/stub-ai/local/models") { $0.respond(status: 200, body: "local") }
        let (data, _) = try await client.send(request("http://localhost:11434/stub-ai/local/models"), to: endpoint("http://localhost:11434/stub-ai/local"))
        #expect(String(decoding: data, as: UTF8.self) == "local")
    }

    @Test func refusesAnAIRequestForAnotherHostSchemeOrPort() async throws {
        StubURLProtocol.register(path: "/stub-ai/refused") { $0.respond(status: 200, body: "no") }
        let endpoint = try endpoint("https://refusing-ai.example.com/stub-ai")
        for refused in ["https://other-ai.example.com/stub-ai/refused", "http://refusing-ai.example.com/stub-ai/refused", "https://refusing-ai.example.com:8443/stub-ai/refused"] {
            await #expect(throws: HTTPClientError.invalidRequest) { try await client.send(request(refused), to: endpoint) }
        }
        #expect(!StubURLProtocol.requested(host: "other-ai.example.com"))
        #expect(!StubURLProtocol.requested(host: "refusing-ai.example.com"))
    }

    @Test func refusesAnAIRedirectToAnotherHost() async throws {
        StubURLProtocol.register(path: "/stub-ai/redirect-away") { $0.redirect(to: "https://ai-redirect-target.example/stub-ai/landing") }
        StubURLProtocol.register(path: "/stub-ai/landing") { $0.respond(status: 200, body: "landed") }
        let (_, response) = try await client.send(request("https://llm.example.com/stub-ai/redirect-away"), to: endpoint("https://llm.example.com/stub-ai"))
        #expect(response.statusCode == 302)
        #expect(!StubURLProtocol.requested(host: "ai-redirect-target.example"))
    }

    @Test func followsAnAIRedirectWithinItsEndpoint() async throws {
        StubURLProtocol.register(path: "/stub-ai/redirect-home") { $0.redirect(to: "https://llm.example.com/stub-ai/home") }
        StubURLProtocol.register(path: "/stub-ai/home") { $0.respond(status: 200, body: "home") }
        let (data, response) = try await client.send(request("https://llm.example.com/stub-ai/redirect-home"), to: endpoint("https://llm.example.com/stub-ai"))
        #expect(response.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self) == "home")
    }

    @Test func theFixedHostsStillRefuseAnAIEndpointsHost() async throws {
        await #expect(throws: HTTPClientError.invalidRequest) { try await client.send(request("https://llm.example.com/stub-ai/x")) }
    }

    /// The allow-list promise: no other file opens connections.
    @Test func noURLSessionOutsideTheNetworkingFolder() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appending(path: "Sources", directoryHint: .isDirectory)
        let networking = sources.appending(path: "LeanMemoCore/Networking", directoryHint: .isDirectory).path + "/"
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            scanned += 1
            guard !file.path.hasPrefix(networking) else { continue }
            if try String(contentsOf: file, encoding: .utf8).contains("URLSession") { offenders.append(file.path) }
        }
        #expect(scanned > 20, "The scan did not find the sources.")
        #expect(offenders.isEmpty, "URLSession outside Networking: \(offenders)")
    }
}
