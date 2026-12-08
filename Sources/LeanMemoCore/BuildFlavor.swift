// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The official build is signed by ILO Applications and enforces the licence; a build from source is a community build.
public enum BuildFlavor: Sendable {
    case official, community

    public static let current: BuildFlavor = {
        #if LEANMEMO_OFFICIAL_BUILD
        .official
        #else
        .community
        #endif
    }()
}
