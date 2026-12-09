// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

/// What the system says about a permission Lean Memo needs.
public enum PermissionStatus: Equatable, Sendable {
    case allowed, denied, notAsked
    /// macOS gives apps no way to ask; the person checks in System Settings.
    case unknown
}

/// One thing the app connects to for one purpose, with the localisation keys for when it does and what it sends.
struct ConnectionUse: Equatable {
    var purposeKey: String
    var triggerKey: String
    var sentKey: String

    init(_ use: NetworkDestination.Use) {
        purposeKey = use.purposeKey
        triggerKey = use.triggerKey
        sentKey = use.sentKey
    }

    private init(purposeKey: String, triggerKey: String, sentKey: String) {
        self.purposeKey = purposeKey
        self.triggerKey = triggerKey
        self.sentKey = sentKey
    }

    /// macOS finds the location and Apple names the place, when the person has asked for the place of a recording to be saved.
    static let appleLocation = ConnectionUse(
        purposeKey: "network.location.purpose", triggerKey: "network.location.trigger", sentKey: "network.location.sent")
}

/// A row of "What connects where": a host, or a system service that has no host of its own, and what it is used for.
struct Connection: Equatable {
    enum Name: Hashable {
        case host(String)
        /// The localisation key of the service's name.
        case service(String)
    }

    var name: Name
    var uses: [ConnectionUse]
}

public struct PrivacyPaneState: Equatable, Sendable {
    public var microphone: PermissionStatus
    public var systemAudio: PermissionStatus
    public var folderPath: String
    /// Decides which hosts are listed and what each is used for.
    public var flavor: BuildFlavor
    /// The AI server the person connected, or nil. It is the one host that is not fixed, so it is listed with the others.
    public var aiEndpoint: AIEndpoint?
    /// The subscription the person connected, whose program sends the text to its vendor, or nil.
    public var aiTool: AIProviderKind?
    /// Whether the place of a recording is saved, and what macOS says about the Location permission.
    public var location: PermissionSwitchState
    /// Whether the calendar is used, and what macOS says about the Calendar permission.
    public var calendar: PermissionSwitchState

    /// Every host this build may contact; empty when it makes no network connections.
    public var destinations: [NetworkDestination] { NetworkDestination.used(by: flavor) }

    /// The hosts, and Apple's location service while the place of a recording is saved: the connections whose host is fixed.
    var connections: [Connection] {
        destinations.map { Connection(name: .host($0.host), uses: $0.uses(in: flavor).map(ConnectionUse.init)) }
            + (location.isOn ? [Connection(name: .service("privacy.network.appleLocation"), uses: [.appleLocation])] : [])
    }

    public init(
        microphone: PermissionStatus, systemAudio: PermissionStatus, folderPath: String, flavor: BuildFlavor, aiEndpoint: AIEndpoint? = nil,
        aiTool: AIProviderKind? = nil,
        location: PermissionSwitchState = PermissionSwitchState(isOn: false, permission: .notAsked),
        calendar: PermissionSwitchState = PermissionSwitchState(isOn: false, permission: .notAsked)
    ) {
        self.microphone = microphone
        self.systemAudio = systemAudio
        self.folderPath = folderPath
        self.flavor = flavor
        self.aiEndpoint = aiEndpoint
        self.aiTool = aiTool
        self.location = location
        self.calendar = calendar
    }
}

public struct PrivacyPaneActions {
    public var openMicrophoneSettings: () -> Void
    public var openSystemAudioSettings: () -> Void
    public var openLocationSettings: () -> Void
    public var openCalendarSettings: () -> Void
    public var appeared: () -> Void

    public init(
        openMicrophoneSettings: @escaping () -> Void, openSystemAudioSettings: @escaping () -> Void,
        openLocationSettings: @escaping () -> Void, openCalendarSettings: @escaping () -> Void, appeared: @escaping () -> Void
    ) {
        self.openMicrophoneSettings = openMicrophoneSettings
        self.openSystemAudioSettings = openSystemAudioSettings
        self.openLocationSettings = openLocationSettings
        self.openCalendarSettings = openCalendarSettings
        self.appeared = appeared
    }
}

public struct PrivacyPane: View {
    private let state: PrivacyPaneState
    private let actions: PrivacyPaneActions
    private let t = Strings()

    public init(state: PrivacyPaneState, actions: PrivacyPaneActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        SettingsForm {
            Section(t("privacy.permissions")) {
                permissionRow(t("privacy.microphone"), state.microphone, open: actions.openMicrophoneSettings)
                permissionRow(t("privacy.systemAudio"), state.systemAudio, open: actions.openSystemAudioSettings)
                permissionRow(t("privacy.location"), state.location, open: actions.openLocationSettings)
                permissionRow(t("privacy.calendar"), state.calendar, open: actions.openCalendarSettings)
            }
            Section {
                LabeledContent(t("recording.folder")) {
                    Text(state.folderPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .help(state.folderPath)
                }
            } header: {
                Text(t("privacy.files"))
            } footer: {
                Text(t("recording.folder.privacy"))
            }
            Section(t("privacy.network")) {
                Text(state.connections.isEmpty && state.aiEndpoint == nil && state.aiTool == nil ? t("privacy.network.none") : t("privacy.network.complete"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(state.connections, id: \.name) { connection in
                    connectionRow(connection)
                }
                if let endpoint = state.aiEndpoint {
                    aiRow(endpoint)
                }
                if let tool = state.aiTool {
                    toolRow(tool)
                }
            }
        }
        .onAppear(perform: actions.appeared)
    }

    private func permissionRow(_ title: String, _ status: PermissionStatus, open: @escaping () -> Void) -> some View {
        permissionRow(title, statusText(status), open: open)
    }

    /// A permission whose feature is off and that macOS was never asked for says so, instead of "Not asked yet".
    private func permissionRow(_ title: String, _ feature: PermissionSwitchState, open: @escaping () -> Void) -> some View {
        permissionRow(title, feature.isOn || feature.permission != .notAsked ? statusText(feature.permission) : t("privacy.permission.notUsed"), open: open)
    }

    private func permissionRow(_ title: String, _ status: String, open: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(t("attention.privacy.action"), action: open).secondaryButton()
        }
    }

    private func statusText(_ status: PermissionStatus) -> String {
        switch status {
        case .allowed: t("privacy.permission.allowed")
        case .denied: t("privacy.permission.denied")
        case .notAsked: t("privacy.permission.notAsked")
        case .unknown: t("privacy.permission.unknown")
        }
    }

    private func connectionRow(_ connection: Connection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name(of: connection)).font(.body.weight(.medium)).textSelection(.enabled)
            ForEach(connection.uses, id: \.purposeKey) { use in
                VStack(alignment: .leading, spacing: 4) {
                    Text(t(use.purposeKey)).foregroundStyle(.secondary)
                    detail(t("privacy.network.when"), t(use.triggerKey))
                    detail(t("privacy.network.sent"), t(use.sentKey))
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func aiRow(_ endpoint: AIEndpoint) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(endpoint.host).font(.body.weight(.medium)).textSelection(.enabled)
            VStack(alignment: .leading, spacing: 4) {
                Text(t("network.ai.purpose")).foregroundStyle(.secondary)
                detail(t("privacy.network.when"), t("network.ai.trigger"))
                detail(t("privacy.network.sent"), endpoint.isLocal ? t("network.ai.sentLocal") : t("network.ai.sent"))
            }
        }
        .padding(.vertical, 2)
    }

    /// A subscription: Lean Memo talks to the program on this Mac, and the program talks to its vendor.
    private func toolRow(_ tool: AIProviderKind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(tool.toolName) (\(tool.vendor))").font(.body.weight(.medium))
            VStack(alignment: .leading, spacing: 4) {
                Text(t("network.ai.purpose")).foregroundStyle(.secondary)
                detail(t("privacy.network.when"), t("network.ai.trigger"))
                detail(t("privacy.network.sent"), "\(t("network.tool.sent.how", tool.toolName, tool.vendor, tool.account)) \(t("network.tool.sent.what"))")
            }
        }
        .padding(.vertical, 2)
    }

    private func name(of connection: Connection) -> String {
        switch connection.name {
        case .host(let host): host
        case .service(let key): t(key)
        }
    }

    private func detail(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 76, alignment: .leading)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
