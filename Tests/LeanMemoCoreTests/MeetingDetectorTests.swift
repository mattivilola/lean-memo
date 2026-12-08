// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct MeetingDetectorTests {
    private let own = "com.mattivilola.leanmemo"
    private let zoom = AudioClient(pid: 1, bundleID: "us.zoom.xos")
    private let chrome = AudioClient(pid: 2, bundleID: "com.google.Chrome.helper")
    private let teams = AudioClient(pid: 3, bundleID: "com.microsoft.teams2")

    private func detector() -> MeetingDetector {
        MeetingDetector(catalog: .standard)
    }

    private func update(_ detector: inout MeetingDetector, _ clients: Set<AudioClient>, ignored: Set<String> = [], at offset: TimeInterval) -> MeetingDetector.Output {
        detector.update(micClients: clients, ownBundleID: own, ignoredAppIDs: ignored, now: date(offset))
    }

    private func candidate(_ id: String) throws -> MeetingCandidate {
        let app = try #require(MeetingAppCatalog.standard.apps.first { $0.id == id })
        return MeetingCandidate(appID: app.id, appName: app.displayName, kind: app.kind)
    }

    @Test func catalogMatching() throws {
        let catalog = MeetingAppCatalog.standard
        #expect(catalog.apps.map(\.id) == ["zoom", "teams", "slack", "webex", "facetime", "safari", "chrome", "edge", "firefox", "arc", "brave"])
        #expect(catalog.app(forBundleID: "com.google.Chrome.helper")?.id == "chrome")
        #expect(catalog.app(forBundleID: "COM.GOOGLE.CHROME")?.id == "chrome")
        #expect(catalog.app(forBundleID: "com.google.ChromeX") == nil)
        #expect(catalog.app(forBundleID: "com.microsoft.teams")?.id == "teams")
        #expect(catalog.app(forBundleID: "com.apple.WebKit.GPU")?.id == "safari")
        #expect(catalog.app(forBundleID: "com.example.other") == nil)
    }

    @Test func sustainBoundary() throws {
        var detector = detector()
        var output = update(&detector, [zoom], at: 0)
        #expect(output.events.isEmpty)
        #expect(output.recheckAt == date(2))
        output = detector.recheck(now: date(1.999))
        #expect(output.events.isEmpty)
        #expect(output.recheckAt == date(2))
        output = detector.recheck(now: date(2))
        #expect(output.events == [.meetingStarted(try candidate("zoom"))])
        #expect(output.recheckAt == nil)
        #expect(update(&detector, [zoom], at: 3).events.isEmpty)
    }

    @Test func helperBundleIDsAndCaseInsensitivity() throws {
        var detector = detector()
        _ = update(&detector, [chrome], at: 0)
        #expect(detector.recheck(now: date(2)).events == [.meetingStarted(try candidate("chrome"))])
        var other = self.detector()
        _ = update(&other, [AudioClient(pid: 9, bundleID: "US.ZOOM.XOS")], at: 0)
        #expect(other.recheck(now: date(2)).events == [.meetingStarted(try candidate("zoom"))])
    }

    @Test func ignoresUnknownNilAndOwnClients() {
        var detector = detector()
        let clients: Set<AudioClient> = [
            AudioClient(pid: 1, bundleID: nil), AudioClient(pid: 2, bundleID: "com.example.other"),
            AudioClient(pid: 3, bundleID: own), AudioClient(pid: 4, bundleID: own.uppercased()),
        ]
        let output = update(&detector, clients, at: 0)
        #expect(output == MeetingDetector.Output(events: [], recheckAt: nil))
    }

    @Test func ignoredAppsAreSkipped() throws {
        var detector = detector()
        var output = update(&detector, [zoom, chrome], ignored: ["zoom"], at: 0)
        #expect(output.recheckAt == date(2))
        output = update(&detector, [zoom, chrome], ignored: ["zoom"], at: 2)
        #expect(output.events == [.meetingStarted(try candidate("chrome"))])
    }

    @Test func nativeBeatsBrowser() throws {
        var detector = detector()
        _ = update(&detector, [chrome, teams], at: 0)
        #expect(detector.recheck(now: date(2)).events == [.meetingStarted(try candidate("teams"))])
    }

    @Test func endsImmediately() throws {
        var detector = detector()
        _ = update(&detector, [zoom], at: 0)
        _ = detector.recheck(now: date(2))
        let output = update(&detector, [], at: 5)
        #expect(output.events == [.meetingEnded(try candidate("zoom"))])
        #expect(output.recheckAt == nil)
    }

    @Test func switchingAppsEndsFirstAndSustainsSecond() throws {
        var detector = detector()
        _ = update(&detector, [chrome], at: 0)
        _ = detector.recheck(now: date(2))
        var output = update(&detector, [zoom], at: 10)
        #expect(output.events == [.meetingEnded(try candidate("chrome"))])
        #expect(output.recheckAt == date(12))
        output = detector.recheck(now: date(12))
        #expect(output.events == [.meetingStarted(try candidate("zoom"))])
    }

    @Test func liveCallSurvivesAHigherPriorityAppJoining() throws {
        var detector = detector()
        _ = update(&detector, [chrome], at: 0)
        _ = detector.recheck(now: date(2))
        var output = update(&detector, [chrome, zoom], at: 10)
        #expect(output == MeetingDetector.Output(events: [], recheckAt: nil))
        output = update(&detector, [zoom], at: 20)
        #expect(output.events == [.meetingEnded(try candidate("chrome"))])
        #expect(output.recheckAt == date(22))
    }

    @Test func switchingToAnAppAfterTheFirstLeft() throws {
        var detector = detector()
        _ = update(&detector, [zoom], at: 0)
        _ = detector.recheck(now: date(2))
        let output = update(&detector, [chrome], at: 10)
        #expect(output.events == [.meetingEnded(try candidate("zoom"))])
        #expect(output.recheckAt == date(12))
    }

    @Test func disappearingDuringSustainEmitsNothing() {
        var detector = detector()
        _ = update(&detector, [zoom], at: 0)
        var output = update(&detector, [], at: 1)
        #expect(output == MeetingDetector.Output(events: [], recheckAt: nil))
        output = update(&detector, [zoom], at: 1.5)
        #expect(output.recheckAt == date(3.5))
        #expect(detector.recheck(now: date(3.4)).events.isEmpty)
    }

    @Test func liveAppBecomingIgnoredEnds() throws {
        var detector = detector()
        _ = update(&detector, [zoom], at: 0)
        _ = detector.recheck(now: date(2))
        let output = update(&detector, [zoom], ignored: ["zoom"], at: 10)
        #expect(output.events == [.meetingEnded(try candidate("zoom"))])
    }

    @Test func candidateKeepsItsClockWhileStillPresent() {
        var detector = detector()
        _ = update(&detector, [zoom], at: 0)
        let output = update(&detector, [zoom, chrome], at: 1)
        #expect(output.recheckAt == date(2))
    }
}
