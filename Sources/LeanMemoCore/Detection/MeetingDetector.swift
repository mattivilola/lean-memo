// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct AudioClient: Hashable, Sendable {
    public var pid: Int32
    public var bundleID: String?

    public init(pid: Int32, bundleID: String?) {
        self.pid = pid
        self.bundleID = bundleID
    }
}

public struct MeetingCandidate: Equatable, Sendable {
    public var appID: String
    public var appName: String
    public var kind: MeetingApp.Kind

    public init(appID: String, appName: String, kind: MeetingApp.Kind) {
        self.appID = appID
        self.appName = appName
        self.kind = kind
    }
}

/// Decides which call is live from the processes currently using the microphone.
public struct MeetingDetector: Sendable {
    public enum Event: Equatable, Sendable {
        case meetingStarted(MeetingCandidate)
        case meetingEnded(MeetingCandidate)
    }

    public struct Output: Equatable, Sendable {
        public var events: [Event]
        /// When to call `recheck(now:)`; set only while a candidate waits out the sustain period.
        public var recheckAt: Date?
    }

    private let catalog: MeetingAppCatalog
    private let sustain: TimeInterval
    private var clients: Set<AudioClient> = []
    private var ownBundleID = ""
    private var ignoredAppIDs: Set<String> = []
    private var live: MeetingCandidate?
    private var pending: (candidate: MeetingCandidate, since: Date)?

    public init(catalog: MeetingAppCatalog, sustain: TimeInterval = 2) {
        self.catalog = catalog
        self.sustain = sustain
    }

    public mutating func update(micClients: Set<AudioClient>, ownBundleID: String, ignoredAppIDs: Set<String>, now: Date) -> Output {
        clients = micClients
        self.ownBundleID = ownBundleID
        self.ignoredAppIDs = ignoredAppIDs
        return evaluate(now: now)
    }

    public mutating func recheck(now: Date) -> Output {
        evaluate(now: now)
    }

    private mutating func evaluate(now: Date) -> Output {
        let present = presentAppIDs()
        var events: [Event] = []
        if let current = live {
            // A live call stays live while its app holds the microphone, even when a higher-priority app joins.
            if present.contains(current.appID) {
                return Output(events: [], recheckAt: nil)
            }
            events.append(.meetingEnded(current))
            live = nil
        }
        guard let app = catalog.apps.first(where: { present.contains($0.id) }) else {
            pending = nil
            return Output(events: events, recheckAt: nil)
        }
        let winner = MeetingCandidate(appID: app.id, appName: app.displayName, kind: app.kind)
        if pending?.candidate.appID != winner.appID {
            pending = (winner, now)
        }
        let since = pending?.since ?? now
        if now.timeIntervalSince(since) >= sustain {
            events.append(.meetingStarted(winner))
            live = winner
            pending = nil
            return Output(events: events, recheckAt: nil)
        }
        return Output(events: events, recheckAt: since.addingTimeInterval(sustain))
    }

    private func presentAppIDs() -> Set<String> {
        Set(clients.compactMap { client -> String? in
            guard let bundleID = client.bundleID,
                  bundleID.caseInsensitiveCompare(ownBundleID) != .orderedSame,
                  let app = catalog.app(forBundleID: bundleID),
                  !ignoredAppIDs.contains(app.id) else { return nil }
            return app.id
        })
    }
}
