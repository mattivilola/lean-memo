// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// An OpenAI-compatible server the person has chosen, made from the address they typed.
///
/// Valid when the scheme is `https`, or `http` with a loopback host, which never leaves the Mac. `NetworkDestination` stays the list
/// of fixed hosts; this is the one host the person adds.
public struct AIEndpoint: Equatable, Sendable {
    /// The address that is filled in until the person changes it.
    public static let defaultAddress = "https://api.openai.com/v1"

    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]

    /// The address without a trailing slash.
    public let baseURL: URL
    /// The host as it is shown: lower case, without brackets around an IPv6 address.
    public let host: String
    /// True for a loopback host, so the text stays on this Mac.
    public let isLocal: Bool
    private let scheme: String
    private let port: Int

    /// Nil when the text is not an address Lean Memo may send to.
    public init?(address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased(),
              let rawHost = components.host?.lowercased(), components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else { return nil }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty else { return nil }
        let isLocal = Self.loopbackHosts.contains(host)
        guard scheme == "https" || (scheme == "http" && isLocal) else { return nil }
        var base = components
        base.scheme = scheme
        while base.path.hasSuffix("/") { base.path.removeLast() }
        guard let baseURL = base.url else { return nil }
        self.baseURL = baseURL
        self.host = host
        self.isLocal = isLocal
        self.scheme = scheme
        port = components.port ?? Self.defaultPort(scheme)
    }

    /// Where chat completions are asked for.
    public var chatCompletionsURL: URL { baseURL.appending(path: "chat/completions") }

    /// Where the models the server offers are listed.
    public var modelsURL: URL { baseURL.appending(path: "models") }

    /// True when `url` has this endpoint's scheme, host and port.
    public func allows(_ url: URL?) -> Bool {
        guard let url, let urlScheme = url.scheme?.lowercased(), let urlHost = url.host()?.lowercased() else { return false }
        return urlScheme == scheme && urlHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")) == host
            && (url.port ?? Self.defaultPort(urlScheme)) == port
    }

    private static func defaultPort(_ scheme: String) -> Int {
        scheme == "https" ? 443 : 80
    }
}
