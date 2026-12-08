// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Every host Lean Memo may contact. Nothing else in the app opens a connection, and the Privacy pane lists these cases.
public enum NetworkDestination: CaseIterable, Sendable {
    case polarLicensing
    /// The update feed and the download links of a release.
    case githubReleases
    /// Where GitHub serves release downloads: a release asset URL redirects here.
    case githubReleaseAssets

    public var host: String {
        switch self {
        case .polarLicensing: "api.polar.sh"
        case .githubReleases: "github.com"
        case .githubReleaseAssets: "release-assets.githubusercontent.com"
        }
    }

    /// Localisation keys for the facts the Privacy pane shows: why the app connects, when, and what it sends.
    public var purposeKey: String {
        switch self {
        case .polarLicensing: "network.polar.purpose"
        case .githubReleases, .githubReleaseAssets: "network.update.purpose"
        }
    }

    public var triggerKey: String {
        switch self {
        case .polarLicensing: "network.polar.trigger"
        case .githubReleases, .githubReleaseAssets: "network.update.trigger"
        }
    }

    public var sentKey: String {
        switch self {
        case .polarLicensing: "network.polar.sent"
        case .githubReleases, .githubReleaseAssets: "network.update.sent"
        }
    }

    public func url(path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        return components.url
    }

    /// True for an HTTPS URL on a host from this list.
    public static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        return allCases.contains { $0.host == host }
    }
}
