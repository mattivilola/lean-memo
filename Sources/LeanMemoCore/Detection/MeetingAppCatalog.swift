// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

public struct MeetingApp: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case native, browser }

    public let id: String
    public let displayName: String
    public let kind: Kind
    public let bundleIDPrefixes: [String]

    public init(id: String, displayName: String, kind: Kind, bundleIDPrefixes: [String]) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.bundleIDPrefixes = bundleIDPrefixes
    }

    /// True for the bundle id itself and for its helper processes, such as `com.google.Chrome.helper`.
    public func matches(bundleID: String) -> Bool {
        let candidate = bundleID.lowercased()
        return bundleIDPrefixes.contains { prefix in
            let prefix = prefix.lowercased()
            return candidate == prefix || candidate.hasPrefix(prefix + ".")
        }
    }
}

public struct MeetingAppCatalog: Sendable {
    /// Apps in priority order: the first match wins when several use the microphone.
    public let apps: [MeetingApp]

    public init(apps: [MeetingApp]) {
        self.apps = apps
    }

    public static let standard = MeetingAppCatalog(apps: [
        MeetingApp(id: "zoom", displayName: "Zoom", kind: .native, bundleIDPrefixes: ["us.zoom.xos"]),
        MeetingApp(id: "teams", displayName: "Microsoft Teams", kind: .native, bundleIDPrefixes: ["com.microsoft.teams2", "com.microsoft.teams"]),
        MeetingApp(id: "slack", displayName: "Slack", kind: .native, bundleIDPrefixes: ["com.tinyspeck.slackmacgap"]),
        MeetingApp(id: "webex", displayName: "Webex", kind: .native, bundleIDPrefixes: ["Cisco-Systems.Spark", "com.webex.meetingmanager"]),
        // FaceTime calls and iPhone calls answered on the Mac are both carried by the system's `avconferenced`, which is the
        // process that holds the microphone, so the two cannot be told apart.
        MeetingApp(
            id: "facetime", displayName: "FaceTime & iPhone", kind: .native,
            bundleIDPrefixes: ["com.apple.FaceTime", "com.apple.mobilephone", "com.apple.avconferenced"]),
        MeetingApp(id: "whatsapp", displayName: "WhatsApp", kind: .native, bundleIDPrefixes: ["net.whatsapp.WhatsApp"]),
        MeetingApp(id: "signal", displayName: "Signal", kind: .native, bundleIDPrefixes: ["org.whispersystems.signal-desktop"]),
        MeetingApp(id: "telegram", displayName: "Telegram", kind: .native, bundleIDPrefixes: ["ru.keepcoder.Telegram", "com.tdesktop.Telegram"]),
        MeetingApp(id: "discord", displayName: "Discord", kind: .native, bundleIDPrefixes: ["com.hnc.Discord"]),
        MeetingApp(id: "viber", displayName: "Viber", kind: .native, bundleIDPrefixes: ["com.viber.osx"]),
        MeetingApp(id: "safari", displayName: "Safari", kind: .browser, bundleIDPrefixes: ["com.apple.Safari", "com.apple.WebKit.GPU"]),
        MeetingApp(id: "chrome", displayName: "Google Chrome", kind: .browser, bundleIDPrefixes: ["com.google.Chrome"]),
        MeetingApp(id: "edge", displayName: "Microsoft Edge", kind: .browser, bundleIDPrefixes: ["com.microsoft.edgemac"]),
        MeetingApp(id: "firefox", displayName: "Firefox", kind: .browser, bundleIDPrefixes: ["org.mozilla.firefox"]),
        MeetingApp(id: "arc", displayName: "Arc", kind: .browser, bundleIDPrefixes: ["company.thebrowser.Browser"]),
        MeetingApp(id: "brave", displayName: "Brave", kind: .browser, bundleIDPrefixes: ["com.brave.Browser"]),
    ])

    public func app(forBundleID bundleID: String) -> MeetingApp? {
        apps.first { $0.matches(bundleID: bundleID) }
    }
}
