// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

enum BundleIdentifierResolver {
    /// Order: the identifier of the outermost `.app` bundle containing the executable (so a browser's
    /// helper process maps to the browser), then the identifier Core Audio reported, then nil.
    static func resolve(
        executablePath: String?, reportedID: String?, bundleIdentifier: (String) -> String?
    ) -> String? {
        if let path = executablePath, let bundlePath = outermostAppBundlePath(in: path),
            let identifier = bundleIdentifier(bundlePath), !identifier.isEmpty
        {
            return identifier
        }
        if let reportedID, !reportedID.isEmpty { return reportedID }
        return nil
    }

    static func outermostAppBundlePath(in path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = components.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return "/" + components[...index].joined(separator: "/")
    }

    static func infoPlistBundleIdentifier(atPath path: String) -> String? {
        Bundle(path: path)?.bundleIdentifier
    }
}
