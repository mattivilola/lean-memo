// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct RecordingPaneState: Equatable, Sendable {
    public var folderPath: String
    public var isCloudSynced: Bool
    public var canChangeFolder: Bool
    public var isMoving: Bool
    public var consentLanguage: ConsentLanguage
    public var customConsentLine: String
    public var effectiveConsentLine: String
    public var screenshotAtStart: Bool
    public var screenshotInterval: ScreenshotInterval
    public var screenshotOnChange: Bool
    public var saveLocation: PermissionSwitchState
    /// The server screenshots are sent to, set only while an AI is connected to a server that is not on this Mac.
    public var aiScreenshotHost: String?

    public init(
        folderPath: String, isCloudSynced: Bool, canChangeFolder: Bool, isMoving: Bool,
        consentLanguage: ConsentLanguage, customConsentLine: String, effectiveConsentLine: String,
        screenshotAtStart: Bool = false, screenshotInterval: ScreenshotInterval = .off, screenshotOnChange: Bool = false,
        saveLocation: PermissionSwitchState = PermissionSwitchState(isOn: false, permission: .notAsked), aiScreenshotHost: String? = nil
    ) {
        self.folderPath = folderPath
        self.isCloudSynced = isCloudSynced
        self.canChangeFolder = canChangeFolder
        self.isMoving = isMoving
        self.consentLanguage = consentLanguage
        self.customConsentLine = customConsentLine
        self.effectiveConsentLine = effectiveConsentLine
        self.screenshotAtStart = screenshotAtStart
        self.screenshotInterval = screenshotInterval
        self.screenshotOnChange = screenshotOnChange
        self.saveLocation = saveLocation
        self.aiScreenshotHost = aiScreenshotHost
    }
}

public struct RecordingPaneActions {
    public var changeFolder: () -> Void
    public var showFolderInFinder: () -> Void
    public var setConsentLanguage: (ConsentLanguage) -> Void
    public var setCustomConsentLine: (String) -> Void
    public var copyConsentLine: () -> Void
    public var setScreenshotAtStart: (Bool) -> Void
    public var setScreenshotInterval: (ScreenshotInterval) -> Void
    public var setScreenshotOnChange: (Bool) -> Void
    public var setSaveLocation: (Bool) -> Void
    public var openLocationSettings: () -> Void

    public init(
        changeFolder: @escaping () -> Void, showFolderInFinder: @escaping () -> Void, setConsentLanguage: @escaping (ConsentLanguage) -> Void,
        setCustomConsentLine: @escaping (String) -> Void, copyConsentLine: @escaping () -> Void,
        setScreenshotAtStart: @escaping (Bool) -> Void, setScreenshotInterval: @escaping (ScreenshotInterval) -> Void,
        setScreenshotOnChange: @escaping (Bool) -> Void, setSaveLocation: @escaping (Bool) -> Void,
        openLocationSettings: @escaping () -> Void
    ) {
        self.changeFolder = changeFolder
        self.showFolderInFinder = showFolderInFinder
        self.setConsentLanguage = setConsentLanguage
        self.setCustomConsentLine = setCustomConsentLine
        self.copyConsentLine = copyConsentLine
        self.setScreenshotAtStart = setScreenshotAtStart
        self.setScreenshotInterval = setScreenshotInterval
        self.setScreenshotOnChange = setScreenshotOnChange
        self.setSaveLocation = setSaveLocation
        self.openLocationSettings = openLocationSettings
    }
}

public struct RecordingPane: View {
    private let state: RecordingPaneState
    private let actions: RecordingPaneActions
    @State private var customLine: String
    private let t = Strings()

    public init(state: RecordingPaneState, actions: RecordingPaneActions) {
        self.state = state
        self.actions = actions
        _customLine = State(initialValue: state.customConsentLine)
    }

    public var body: some View {
        SettingsForm {
            FolderSection(
                folderPath: state.folderPath, isCloudSynced: state.isCloudSynced, canChange: state.canChangeFolder, isMoving: state.isMoving,
                change: actions.changeFolder, showInFinder: actions.showFolderInFinder)
            screenshotsSection
            placeSection
            consentSection
        }
    }

    private var screenshotsSection: some View {
        Section {
            Toggle(t("recording.screenshots.start"), isOn: Binding(get: { state.screenshotAtStart }, set: { actions.setScreenshotAtStart($0) }))
            Picker(t("recording.screenshots.interval"), selection: Binding(get: { state.screenshotInterval }, set: { actions.setScreenshotInterval($0) })) {
                ForEach(ScreenshotInterval.allCases, id: \.self) { interval in
                    Text(t("recording.screenshots.interval.\(interval.rawValue)")).tag(interval)
                }
            }
            Toggle(t("recording.screenshots.change"), isOn: Binding(get: { state.screenshotOnChange }, set: { actions.setScreenshotOnChange($0) }))
        } header: {
            Text(t("recording.screenshots"))
        } footer: {
            if let host = state.aiScreenshotHost {
                Text("\(t("recording.screenshots.detail")) \(t("recording.screenshots.ai", host))")
            } else {
                Text(t("recording.screenshots.detail"))
            }
        }
    }

    private var placeSection: some View {
        Section {
            PermissionSwitch(
                title: t("recording.place.save"), refusedMessage: t("recording.place.refused"), state: state.saveLocation,
                set: actions.setSaveLocation, openSettings: actions.openLocationSettings)
        } header: {
            Text(t("recording.place"))
        } footer: {
            Text(t("recording.place.detail"))
        }
    }

    private var consentSection: some View {
        Section(t("recording.consent")) {
            Picker(t("recording.consent.language"), selection: Binding(get: { state.consentLanguage }, set: { actions.setConsentLanguage($0) })) {
                Text("English").tag(ConsentLanguage.english)
                Text("Suomi").tag(ConsentLanguage.finnish)
                Text("Español").tag(ConsentLanguage.spanish)
            }
            TextField(
                t("recording.consent.custom"), text: $customLine, prompt: Text(ConsentLine.text(for: state.consentLanguage)), axis: .vertical
            )
            .lineLimit(1...3)
            .onChange(of: customLine) { _, line in actions.setCustomConsentLine(line) }
            ConsentLineRows(line: state.effectiveConsentLine, title: t("recording.consent.preview"), copy: actions.copyConsentLine)
        }
    }
}

/// The recordings folder with its path and buttons, the cloud warning and the statement about the files, as a form section.
struct FolderSection: View {
    let folderPath: String
    let isCloudSynced: Bool
    let canChange: Bool
    let isMoving: Bool
    let change: () -> Void
    let showInFinder: () -> Void
    private let t = Strings()

    var body: some View {
        Section {
            LabeledContent(t("recording.folder")) {
                Text(folderPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .help(folderPath)
            }
            HStack {
                Spacer()
                if isMoving {
                    ProgressView().controlSize(.small)
                    Text(t("recording.folder.moving")).foregroundStyle(.secondary)
                }
                Button(t("recording.folder.change"), action: change)
                    .disabled(!canChange)
                    .help(canChange || isMoving ? "" : t("recording.folder.busy"))
                Button(t("row.showInFinder"), action: showInFinder)
            }
            .secondaryButton()
            if isCloudSynced {
                Label {
                    Text(t("recording.folder.cloud")).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                }
            }
        } footer: {
            Text(t("recording.folder.privacy"))
        }
    }
}

/// The consent line as it will be copied, and the button that copies it. `title` is shown above the line when given.
struct ConsentLineRows: View {
    let line: String
    let title: String?
    let copy: () -> Void
    private let t = Strings()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.callout.weight(.medium)) }
            Text(line)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        HStack {
            Spacer()
            Button(t("recording.consent.copy"), action: copy).secondaryButton()
        }
    }
}
