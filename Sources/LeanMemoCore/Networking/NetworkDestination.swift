// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Every host Lean Memo may contact. Nothing else in the app opens a connection, and the Privacy pane lists these cases.
public enum NetworkDestination: CaseIterable, Sendable {
    case polarLicensing
    /// Where the releases and the speech model files are published.
    case gitHub
    /// Where GitHub serves release downloads: a release asset URL redirects here.
    case gitHubDownloads

    /// One thing a host is used for.
    public enum Use: Sendable {
        case licensing, updates, speechModel

        /// Localisation keys for the facts the Privacy pane shows: why the app connects, when, and what it sends.
        public var purposeKey: String {
            switch self {
            case .licensing: "network.polar.purpose"
            case .updates: "network.update.purpose"
            case .speechModel: "network.speechModel.purpose"
            }
        }

        public var triggerKey: String {
            switch self {
            case .licensing: "network.polar.trigger"
            case .updates: "network.update.trigger"
            case .speechModel: "network.speechModel.trigger"
            }
        }

        public var sentKey: String {
            switch self {
            case .licensing: "network.polar.sent"
            case .updates: "network.update.sent"
            case .speechModel: "network.speechModel.sent"
            }
        }
    }

    public var host: String {
        switch self {
        case .polarLicensing: "api.polar.sh"
        case .gitHub: "github.com"
        case .gitHubDownloads: "release-assets.githubusercontent.com"
        }
    }

    /// What a build of this flavour uses the host for. The licence check and the updater exist only in the official build.
    public func uses(in flavor: BuildFlavor) -> [Use] {
        switch self {
        case .polarLicensing: flavor == .official ? [.licensing] : []
        case .gitHub, .gitHubDownloads: flavor == .official ? [.updates, .speechModel] : [.speechModel]
        }
    }

    /// The destinations a build of this flavour can contact.
    public static func used(by flavor: BuildFlavor) -> [NetworkDestination] {
        allCases.filter { !$0.uses(in: flavor).isEmpty }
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
