// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import BakeoffCore
import Foundation
import WhisperKit

/// WhisperKit (Core ML). Long audio is handled by WhisperKit's own 30 s seek loop.
final class WhisperKitEngine: TranscriptionEngine {
    let name: String
    private let modelFolder: URL
    private var kit: WhisperKit?

    init(name: String, modelFolder: URL) {
        self.name = name
        self.modelFolder = modelFolder
    }

    func prepare() async throws {
        let configuration = WhisperKitConfig(
            modelFolder: modelFolder.path, verbose: false, logLevel: .error, prewarm: false, load: true, download: false)
        kit = try await WhisperKit(configuration)
        _ = try await transcribe(samples16k: warmUpSamples, language: .auto)
    }

    func transcribe(samples16k: [Float], language: LanguageHint) async throws -> [Segment] {
        guard let kit else { throw ToolError("WhisperKit engine is not prepared") }
        let options = DecodingOptions(
            task: .transcribe, language: language == .auto ? nil : language.rawValue,
            detectLanguage: language == .auto, skipSpecialTokens: true)
        let results = try await kit.transcribe(audioArray: samples16k, decodeOptions: options)
        return results.flatMap(\.segments).map {
            Segment(start: Double($0.start), end: Double($0.end), text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
