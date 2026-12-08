// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
import LeanMemoCore

@Suite struct BuildFlavorTests {
    /// `make test OFFICIAL=1` exports the variable that Package.swift reads, so a stale build of the core module fails here.
    @Test func currentFlavorFollowsTheBuildEnvironment() {
        let expected: BuildFlavor = ProcessInfo.processInfo.environment["LEANMEMO_OFFICIAL_BUILD"] == "1" ? .official : .community
        #expect(BuildFlavor.current == expected)
    }
}
