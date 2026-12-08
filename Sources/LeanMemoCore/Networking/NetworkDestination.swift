// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Every host Lean Memo may contact. Nothing else in the app opens a connection, and the Privacy pane lists these cases.
public enum NetworkDestination: CaseIterable, Sendable {
    case polarLicensing
    /// Where the speech model files are published, and the host that redirects to the download servers.
    case gitHub
    case gitHubDownloads

    public var host: String {
        switch self {
        case .polarLicensing: "api.polar.sh"
        case .gitHub: "github.com"
        case .gitHubDownloads: "release-assets.githubusercontent.com"
        }
    }

    /// Localisation keys for the facts the Privacy pane shows: why the app connects, when, and what it sends.
    public var purposeKey: String {
        switch self {
        case .polarLicensing: "network.polar.purpose"
        case .gitHub: "network.gitHub.purpose"
        case .gitHubDownloads: "network.gitHubDownloads.purpose"
        }
    }

    public var triggerKey: String {
        switch self {
        case .polarLicensing: "network.polar.trigger"
        case .gitHub: "network.gitHub.trigger"
        case .gitHubDownloads: "network.gitHubDownloads.trigger"
        }
    }

    public var sentKey: String {
        switch self {
        case .polarLicensing: "network.polar.sent"
        case .gitHub: "network.gitHub.sent"
        case .gitHubDownloads: "network.gitHubDownloads.sent"
        }
    }

    /// The destinations a build of this flavour can contact. The licence check exists only in the official build.
    public static func used(by flavor: BuildFlavor) -> [NetworkDestination] {
        allCases.filter { destination in
            switch destination {
            case .polarLicensing: flavor == .official
            case .gitHub, .gitHubDownloads: true
            }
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
