// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing
@testable import LeanMemoCapture

@Suite struct BundleIdentifierResolverTests {
    private let identifiers = [
        "/Applications/Zoom.app": "us.zoom.xos",
        "/Applications/Google Chrome.app": "com.google.Chrome",
        "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app":
            "com.google.Chrome.helper",
    ]

    private func resolve(_ path: String?, reported: String?) -> String? {
        BundleIdentifierResolver.resolve(executablePath: path, reportedID: reported) { identifiers[$0] }
    }

    @Test func appInApplications() {
        #expect(resolve("/Applications/Zoom.app/Contents/MacOS/zoom.us", reported: "ignored") == "us.zoom.xos")
    }

    @Test func nestedHelperResolvesToTheOutermostApp() {
        let path =
            "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        #expect(resolve(path, reported: "com.google.Chrome.helper") == "com.google.Chrome")
    }

    @Test func plainExecutableUsesTheReportedIdentifier() {
        #expect(resolve("/usr/local/bin/tool", reported: "org.example.tool") == "org.example.tool")
    }

    @Test func plainExecutableWithoutReportedIdentifier() {
        #expect(resolve("/usr/local/bin/tool", reported: nil) == nil)
        #expect(resolve("/usr/local/bin/tool", reported: "") == nil)
        #expect(resolve(nil, reported: nil) == nil)
    }

    @Test func bundleWithoutIdentifierFallsBackToTheReportedOne() {
        #expect(resolve("/Applications/Unknown.app/Contents/MacOS/x", reported: "org.example.x") == "org.example.x")
        #expect(resolve("/Applications/Unknown.app/Contents/MacOS/x", reported: nil) == nil)
    }

    @Test func findsTheOutermostBundlePath() {
        #expect(BundleIdentifierResolver.outermostAppBundlePath(in: "/a/B.app/Contents/C.app/x") == "/a/B.app")
        #expect(BundleIdentifierResolver.outermostAppBundlePath(in: "/usr/bin/true") == nil)
    }
}
