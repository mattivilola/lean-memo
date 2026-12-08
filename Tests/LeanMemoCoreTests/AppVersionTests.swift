// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing
@testable import LeanMemoCore

@Suite struct AppVersionTests {
    @Test func parsesValidVersions() throws {
        let version = try #require(AppVersion("1.4.2"))
        #expect(version.major == 1)
        #expect(version.minor == 4)
        #expect(version.patch == 2)
        #expect(version.description == "1.4.2")
        #expect(AppVersion("0.0.0") != nil)
        #expect(AppVersion("10.20.30") != nil)
    }

    @Test(arguments: ["", "1.2", "1.2.3.4", "1.a.3", "-1.2.3", "1.-2.3", " 1.2.3", "1.2.3 ", "1. 2.3", "v1.2.3", "1..3", "1.2.", "١.٢.٣", "99999999999999999999.0.0"])
    func rejectsInvalidVersions(input: String) {
        #expect(AppVersion(input) == nil)
    }

    @Test func ordersNumerically() throws {
        let low = try #require(AppVersion("1.9.0"))
        let high = try #require(AppVersion("1.10.0"))
        #expect(low < high)
        #expect(try #require(AppVersion("1.2.3")) < #require(AppVersion("1.2.4")))
        #expect(try #require(AppVersion("1.9.9")) < #require(AppVersion("2.0.0")))
        #expect(try #require(AppVersion("2.0.0")) == #require(AppVersion("2.0.0")))
    }
}
