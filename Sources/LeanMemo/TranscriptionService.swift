// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoSpeech
import LeanMemoUI
import Observation

/// Connects the transcription queue to the app: it gives the queue the library, the model, the settings and whether
/// a recording is in progress, and shows what the queue does in the status item, the popover and the settings.
@MainActor @Observable
final class TranscriptionService {
    private(set) var state = TranscriptionQueueState.idle
    /// The prompt to download the speech model stays hidden until the next launch once it is dismissed.
    private(set) var isModelPromptDismissed = false

    @ObservationIgnored let installer: SpeechModelInstaller
    @ObservationIgnored private let coordinator: CaptureCoordinator
    @ObservationIgnored private let queue: TranscriptionQueue?
    @ObservationIgnored private var chain: Task<Void, Never>?
    @ObservationIgnored private var powerObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var isRecording = false
    @ObservationIgnored private var isModelInstalled = false

    /// `workerURL` is nil when the worker is missing from the app; transcription is then unavailable.
    init(
        settings: AppSettings, installer: SpeechModelInstaller, modelStore: SpeechModelStore, coordinator: CaptureCoordinator,
        workerURL: URL?
    ) {
        self.installer = installer
        self.coordinator = coordinator
        guard let workerURL else {
            AppLog.app.error("the transcription worker is missing from the app; transcripts are unavailable")
            queue = nil
            return
        }
        let (states, publish) = AsyncStream.makeStream(of: TranscriptionQueueState.self)
        queue = TranscriptionQueue(
            models: { modelStore.urls },
            options: {
                let vocabulary = settings.transcriptionVocabulary
                let language = settings.transcriptionLanguage
                return TranscriptionQueue.Options(
                    language: language == .auto ? .auto : .fixed(language.rawValue), prompt: vocabulary.isEmpty ? nil : vocabulary)
            },
            worker: { WorkerClient().run($0, executable: workerURL) },
            publish: { publish.yield($0) })
        Task { [weak self] in
            for await state in states { self?.apply(state) }
        }
    }

    isolated deinit {
        if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
    }

    /// Call once at launch, after the library is open.
    func start(store: SessionStore?) {
        libraryChanged(store)
        observeChanges(of: { [coordinator] in coordinator.phase.isActiveRecording }, apply: { [weak self] in self?.recordingChanged($0) })
        observeChanges(of: { [installer] in installer.status == .installed }, apply: { [weak self] in self?.modelChanged(isInstalled: $0) })
        powerObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.powerStateChanged() }
        }
        powerStateChanged()
    }

    /// Stops the running job and leaves its session to be picked up again at the next launch.
    func stop() async {
        guard let queue else { return }
        send { await $0.setLibrary(nil) }
        await chain?.value
        await queue.idle()
    }

    // MARK: Inputs

    func libraryChanged(_ store: SessionStore?) {
        let library = store.map(TranscriptionLibrary.init(store:))
        send { await $0.setLibrary(library) }
    }

    func retry(sessionID: Int64) {
        send { await $0.retry(sessionID: sessionID) }
    }

    /// Makes a new transcript of a session, for example after the language changed.
    func transcribeAgain(sessionID: Int64) {
        send { await $0.transcribeAgain(sessionID: sessionID) }
    }

    func dismissModelPrompt() {
        isModelPromptDismissed = true
    }

    /// Installing the model starts the work that waited for it; deleting it shows that work as waiting.
    private func modelChanged(isInstalled: Bool) {
        guard isInstalled != isModelInstalled else { return }
        isModelInstalled = isInstalled
        send { await $0.kick() }
    }

    private func recordingChanged(_ isRecording: Bool) {
        guard isRecording != self.isRecording else { return }
        self.isRecording = isRecording
        if isRecording {
            send { await $0.setRecording(true) }
        } else {
            // The recording's session becomes a pending transcript once the coordinator has finished writing it.
            Task { [coordinator] in
                await coordinator.idle()
                send { await $0.setRecording(false) }
            }
        }
    }

    private func powerStateChanged() {
        let isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        send { await $0.setLowPowerMode(isLowPowerMode) }
    }

    /// Calls reach the queue in the order they were made.
    private func send(_ work: @escaping @Sendable (TranscriptionQueue) async -> Void) {
        guard let queue else { return }
        let previous = chain
        chain = Task {
            await previous?.value
            await work(queue)
        }
    }

    // MARK: Output

    private func apply(_ state: TranscriptionQueueState) {
        self.state = state
        coordinator.setProcessing(state.running != nil)
    }

    /// What the settings pane says about the queue, or nil when there is nothing to say.
    var activity: TranscriptionPaneState.Activity? {
        if let running = state.running {
            let position = state.finished + 1
            return .transcribing(position: position, total: position + state.waiting, percent: Int((running.fraction * 100).rounded()))
        }
        guard state.waiting > 0, let hold = state.hold else { return nil }
        switch hold {
        case .noModel: return .waitingForModel(count: state.waiting)
        case .recording: return .pausedWhileRecording
        case .lowPowerMode: return .pausedInLowPowerMode
        }
    }

    /// True when recordings wait for a speech model that is not downloaded, and the person has not waved it away.
    var needsSpeechModel: Bool {
        state.hold == .noModel && !isModelPromptDismissed
    }
}
