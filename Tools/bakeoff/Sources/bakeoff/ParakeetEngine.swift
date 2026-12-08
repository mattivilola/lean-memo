// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import BakeoffCore
import FluidAudio
import Foundation

/// Parakeet TDT through FluidAudio. FluidAudio splits long audio into overlapping 15 s windows itself.
final class ParakeetEngine: TranscriptionEngine {
    /// A new segment starts after a pause this long or after sentence-ending punctuation.
    private static let segmentGapSeconds = 1.0

    let name: String
    private let version: AsrModelVersion
    private let directory: URL
    private var manager: AsrManager?

    init(name: String, version: AsrModelVersion, directory: URL) {
        self.name = name
        self.version = version
        self.directory = directory
    }

    func prepare() async throws {
        let models = try await AsrModels.load(from: directory, version: version)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
        _ = try await transcribe(samples16k: warmUpSamples, language: .auto)
    }

    func transcribe(samples16k: [Float], language: LanguageHint) async throws -> [Segment] {
        guard let manager else { throw ToolError("Parakeet engine is not prepared") }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let hint: Language? = language == .auto ? nil : Language(rawValue: language.rawValue)
        let result = try await manager.transcribe(samples16k, decoderState: &state, language: hint)
        let words = buildWordTimings(from: result.tokenTimings ?? [])
        guard !words.isEmpty else {
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [Segment(start: 0, end: result.duration, text: text)]
        }
        var segments: [Segment] = []
        var current: [WordTiming] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            segments.append(Segment(start: first.startTime, end: last.endTime, text: current.map(\.word).joined(separator: " ")))
            current = []
        }
        for word in words {
            if let previous = current.last,
                word.startTime - previous.endTime >= Self.segmentGapSeconds || Self.endsSentence(previous.word)
            {
                flush()
            }
            current.append(word)
        }
        flush()
        return segments
    }

    private static func endsSentence(_ word: String) -> Bool {
        guard let last = word.last else { return false }
        return last == "." || last == "?" || last == "!"
    }
}
