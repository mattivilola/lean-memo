// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import BakeoffCore
import Foundation
import whisper

/// whisper.cpp with Metal. Long audio is handled by whisper.cpp's own 30 s sliding window.
final class WhisperCppEngine: TranscriptionEngine {
    let name: String
    private let modelURL: URL
    private var context: OpaquePointer?

    init(name: String, modelURL: URL) {
        self.name = name
        self.modelURL = modelURL
    }

    deinit {
        if let context { whisper_free(context) }
    }

    func prepare() async throws {
        var parameters = whisper_context_default_params()
        parameters.use_gpu = true
        guard let context = whisper_init_from_file_with_params(modelURL.path, parameters) else {
            throw ToolError("whisper.cpp could not load \(modelURL.path)")
        }
        self.context = context
        _ = try await transcribe(samples16k: warmUpSamples, language: .auto)
    }

    func transcribe(samples16k: [Float], language: LanguageHint) async throws -> [Segment] {
        guard let context else { throw ToolError("whisper.cpp engine is not prepared") }
        var parameters = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        parameters.n_threads = Int32(min(8, ProcessInfo.processInfo.activeProcessorCount))
        parameters.print_special = false
        parameters.print_progress = false
        parameters.print_realtime = false
        parameters.print_timestamps = false
        parameters.translate = false
        let status = language.rawValue.withCString { code in
            parameters.language = code
            return whisper_full(context, parameters, samples16k, Int32(samples16k.count))
        }
        guard status == 0 else { throw ToolError("whisper_full failed with status \(status)") }
        return (0..<whisper_full_n_segments(context)).map { index in
            Segment(
                start: Double(whisper_full_get_segment_t0(context, index)) / 100,
                end: Double(whisper_full_get_segment_t1(context, index)) / 100,
                text: String(cString: whisper_full_get_segment_text(context, index))
                    .trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
