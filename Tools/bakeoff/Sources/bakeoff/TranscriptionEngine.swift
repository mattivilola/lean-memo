// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import BakeoffCore
import Foundation

/// A speech-to-text engine under test.
protocol TranscriptionEngine {
    var name: String { get }
    /// Loads the model and runs a short warm-up so first-call costs are counted as load time.
    func prepare() async throws
    /// Transcribes 16 kHz mono audio of any length.
    func transcribe(samples16k: [Float], language: LanguageHint) async throws -> [Segment]
}

extension TranscriptionEngine {
    /// Two seconds of silence, used for the warm-up run.
    var warmUpSamples: [Float] { [Float](repeating: 0, count: 32_000) }
}

enum Engines {
    static func make(_ spec: EngineSpec, modelURL: URL) -> any TranscriptionEngine {
        switch spec.source {
        case .file, .conversion:
            return WhisperCppEngine(name: spec.title, modelURL: modelURL)
        case .whisperKit:
            return WhisperKitEngine(name: spec.title, modelFolder: modelURL)
        case .parakeet(let version):
            return ParakeetEngine(name: spec.title, version: version, directory: modelURL)
        }
    }
}
