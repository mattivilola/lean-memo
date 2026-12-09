// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct RecordingPaneState: Equatable, Sendable {
    public var folderPath: String
    public var isCloudSynced: Bool
    public var canChangeFolder: Bool
    public var isMoving: Bool
    public var retention: AudioRetention
    public var consentLanguage: ConsentLanguage
    public var customConsentLine: String
    public var effectiveConsentLine: String

    public init(
        folderPath: String, isCloudSynced: Bool, canChangeFolder: Bool, isMoving: Bool, retention: AudioRetention,
        consentLanguage: ConsentLanguage, customConsentLine: String, effectiveConsentLine: String
    ) {
        self.folderPath = folderPath
        self.isCloudSynced = isCloudSynced
        self.canChangeFolder = canChangeFolder
        self.isMoving = isMoving
        self.retention = retention
        self.consentLanguage = consentLanguage
        self.customConsentLine = customConsentLine
        self.effectiveConsentLine = effectiveConsentLine
    }
}

public struct RecordingPaneActions {
    public var changeFolder: () -> Void
    public var showFolderInFinder: () -> Void
    public var setRetention: (AudioRetention) -> Void
    public var setConsentLanguage: (ConsentLanguage) -> Void
    public var setCustomConsentLine: (String) -> Void
    public var copyConsentLine: () -> Void

    public init(
        changeFolder: @escaping () -> Void, showFolderInFinder: @escaping () -> Void,
        setRetention: @escaping (AudioRetention) -> Void, setConsentLanguage: @escaping (ConsentLanguage) -> Void,
        setCustomConsentLine: @escaping (String) -> Void, copyConsentLine: @escaping () -> Void
    ) {
        self.changeFolder = changeFolder
        self.showFolderInFinder = showFolderInFinder
        self.setRetention = setRetention
        self.setConsentLanguage = setConsentLanguage
        self.setCustomConsentLine = setCustomConsentLine
        self.copyConsentLine = copyConsentLine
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
            Section {
                Picker(t("recording.retention"), selection: Binding(get: { state.retention }, set: { actions.setRetention($0) })) {
                    Text(t("retention.sevenDays")).tag(AudioRetention.days7)
                    Text(t("retention.thirtyDays")).tag(AudioRetention.days30)
                    Text(t("retention.ninetyDays")).tag(AudioRetention.days90)
                    Text(t("retention.sixMonths")).tag(AudioRetention.days180)
                    Text(t("retention.oneYear")).tag(AudioRetention.days365)
                    Text(t("retention.forever")).tag(AudioRetention.forever)
                }
            } footer: {
                Text(t("recording.retention.detail"))
            }
            consentSection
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
