// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

public struct TranscriptionPaneState: Equatable, Sendable {
    /// What the transcription queue is doing, shown as a line at the bottom of the pane.
    public enum Activity: Equatable, Sendable {
        case transcribing(position: Int, total: Int, percent: Int)
        case waitingForModel(count: Int)
        case pausedWhileRecording
        case pausedInLowPowerMode
    }

    public var modelName: String
    public var modelBytes: Int64
    public var model: SpeechModelInstaller.Status
    public var failure: SpeechModelInstaller.Failure?
    public var language: TranscriptionLanguage
    public var vocabulary: String
    public var activity: Activity?

    public init(
        modelName: String, modelBytes: Int64, model: SpeechModelInstaller.Status, failure: SpeechModelInstaller.Failure? = nil,
        language: TranscriptionLanguage, vocabulary: String, activity: Activity? = nil
    ) {
        self.modelName = modelName
        self.modelBytes = modelBytes
        self.model = model
        self.failure = failure
        self.language = language
        self.vocabulary = vocabulary
        self.activity = activity
    }
}

public struct TranscriptionPaneActions {
    /// Starts the download, or continues one that was cancelled.
    public var download: () -> Void
    public var cancelDownload: () -> Void
    public var deleteModel: () -> Void
    public var setLanguage: (TranscriptionLanguage) -> Void
    public var setVocabulary: (String) -> Void

    public init(
        download: @escaping () -> Void, cancelDownload: @escaping () -> Void, deleteModel: @escaping () -> Void,
        setLanguage: @escaping (TranscriptionLanguage) -> Void, setVocabulary: @escaping (String) -> Void
    ) {
        self.download = download
        self.cancelDownload = cancelDownload
        self.deleteModel = deleteModel
        self.setLanguage = setLanguage
        self.setVocabulary = setVocabulary
    }
}

public struct TranscriptionPane: View {
    private let state: TranscriptionPaneState
    private let actions: TranscriptionPaneActions
    @State private var vocabulary: String
    private let t = Strings()

    public init(state: TranscriptionPaneState, actions: TranscriptionPaneActions) {
        self.state = state
        self.actions = actions
        _vocabulary = State(initialValue: state.vocabulary)
    }

    public var body: some View {
        SettingsForm {
            SpeechModelSection(state: state, actions: actions, showsHint: true, canDelete: true)
            LanguageSection(language: state.language, setLanguage: actions.setLanguage)
            Section {
                TextField(t("transcription.terms"), text: $vocabulary, prompt: Text(t("transcription.terms.example")).foregroundStyle(.tertiary), axis: .vertical)
                    .lineLimit(3, reservesSpace: true)
                    .onChange(of: vocabulary) { _, terms in actions.setVocabulary(terms) }
            } footer: {
                Text(t("transcription.terms.detail"))
            }
            if let activity = state.activity {
                Section { activityLine(activity) }
            }
        }
    }

    // MARK: Queue

    private func activityLine(_ activity: TranscriptionPaneState.Activity) -> some View {
        HStack(spacing: 8) {
            if case .transcribing = activity { ProgressView().controlSize(.small) }
            Text(text(for: activity))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private func text(for activity: TranscriptionPaneState.Activity) -> String {
        switch activity {
        case .transcribing(_, let total, let percent) where total <= 1: t("transcription.status.transcribingOne", percent)
        case .transcribing(let position, let total, let percent): t("transcription.status.transcribing", position, total, percent)
        case .waitingForModel(let count): t.plural("transcription.status.noModel", count: count)
        case .pausedWhileRecording: t("transcription.status.recording")
        case .pausedInLowPowerMode: t("transcription.status.lowPower")
        }
    }
}

/// The speech model: its name and size, the download button, the progress and what went wrong, as a form section.
/// `showsHint` is the line about what the model is for while it is not downloaded; `canDelete` the button that removes it.
struct SpeechModelSection: View {
    let state: TranscriptionPaneState
    let actions: TranscriptionPaneActions
    let showsHint: Bool
    let canDelete: Bool
    @State private var isConfirmingDelete = false
    @Environment(\.locale) private var locale
    private let t = Strings()

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("transcription.model")).font(.body.weight(.medium))
                        Text(t("transcription.model.nameSize", state.modelName, WholeMegabytes.string(state.modelBytes, locale: locale)))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    modelButton.secondaryButton()
                }
                modelStatus
                if let failure = state.failure {
                    Label {
                        Text(message(for: failure)).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                    }
                    .font(.callout)
                }
            }
            .padding(.vertical, 2)
        }
        .confirmationDialog(t("transcription.model.delete.title"), isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button(t("row.deleteConfirm"), role: .destructive, action: actions.deleteModel)
        } message: {
            Text(t("transcription.model.delete.message"))
        }
    }

    @ViewBuilder private var modelButton: some View {
        switch state.model {
        case .notInstalled:
            Button(t("transcription.model.download"), action: actions.download)
        case .partial:
            Button(t("transcription.model.resume"), action: actions.download)
        case .downloading:
            Button(t("action.cancel"), action: actions.cancelDownload)
        case .installed:
            if canDelete { Button(t("transcription.model.delete"), role: .destructive) { isConfirmingDelete = true } }
        }
    }

    @ViewBuilder private var modelStatus: some View {
        switch state.model {
        case .notInstalled:
            if showsHint {
                Text(t("transcription.model.needed"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .partial(let bytes), .downloading(let bytes):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(min(bytes, state.modelBytes)), total: Double(max(state.modelBytes, 1)))
                Text(t("transcription.model.progress", WholeMegabytes.string(bytes, locale: locale), WholeMegabytes.string(state.modelBytes, locale: locale)))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        case .installed:
            Label {
                Text(t("transcription.model.installed"))
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
            }
            .font(.callout)
        }
    }

    private func message(for failure: SpeechModelInstaller.Failure) -> String {
        switch failure {
        case .noConnection: t("transcription.error.connection")
        case .checksum: t("transcription.error.checksum")
        case .notEnoughSpace(let bytes): t("transcription.error.space", WholeMegabytes.string(bytes, locale: locale))
        case .other: t("transcription.error.other")
        }
    }
}

/// The language of the speech in recordings, as a form section.
struct LanguageSection: View {
    let language: TranscriptionLanguage
    let setLanguage: (TranscriptionLanguage) -> Void
    private let t = Strings()

    var body: some View {
        Section {
            Picker(t("transcription.language"), selection: Binding(get: { language }, set: { setLanguage($0) })) {
                Text(t("transcription.language.auto")).tag(TranscriptionLanguage.auto)
                Text(t("transcription.language.english")).tag(TranscriptionLanguage.english)
                Text(t("transcription.language.finnish")).tag(TranscriptionLanguage.finnish)
                Text(t("transcription.language.spanish")).tag(TranscriptionLanguage.spanish)
            }
        } footer: {
            Text(t("transcription.language.detail"))
        }
    }
}
