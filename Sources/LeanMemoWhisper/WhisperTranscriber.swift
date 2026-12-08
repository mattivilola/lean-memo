// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoSpeech
import whisper

public enum WhisperError: Error, Equatable, Sendable {
    case modelNotFound(path: String)
    case modelLoadFailed(path: String)
    case unsupportedLanguage(String)
    case transcriptionFailed(status: Int32)
}

/// whisper.cpp with Metal. Greedy decoding, windows independent of each other, whisper.cpp's built-in voice
/// activity detection on. The C context lives inside this actor and nowhere else.
public actor WhisperTranscriber: Transcriber {
    /// Owns the C context and frees it when the transcriber goes away.
    private final class Context {
        let pointer: OpaquePointer

        init(_ pointer: OpaquePointer) {
            self.pointer = pointer
        }

        deinit {
            whisper_free(pointer)
        }
    }

    public nonisolated let modelName: String
    private let modelURL: URL
    private let vadModelURL: URL
    private var context: Context?

    public init(modelURL: URL, vadModelURL: URL) {
        self.modelURL = modelURL
        self.vadModelURL = vadModelURL
        self.modelName = Self.name(of: modelURL)
    }

    public func prepare() throws {
        guard context == nil else { return }
        for url in [modelURL, vadModelURL] where !FileManager.default.fileExists(atPath: url.path) {
            throw WhisperError.modelNotFound(path: url.path)
        }
        whisper_log_set({ level, text, _ in
            if level == GGML_LOG_LEVEL_ERROR, let text { SpeechLog.worker.error("whisper.cpp: \(String(cString: text))") }
        }, nil)
        var parameters = whisper_context_default_params()
        parameters.use_gpu = true
        guard let context = whisper_init_from_file_with_params(modelURL.path, parameters) else {
            throw WhisperError.modelLoadFailed(path: modelURL.path)
        }
        self.context = Context(context)
    }

    public func transcribe(samples16k: [Float], language: LanguageChoice, prompt: String?) throws -> Transcription {
        try prepare()
        guard let context = context?.pointer else { throw WhisperError.modelLoadFailed(path: modelURL.path) }
        let code: String
        switch language {
        case .auto: code = "auto"
        case .fixed(let fixed):
            guard whisper_lang_id(fixed) >= 0 else { throw WhisperError.unsupportedLanguage(fixed) }
            code = fixed
        }
        var parameters = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        parameters.n_threads = Int32(min(8, ProcessInfo.processInfo.activeProcessorCount))
        parameters.print_special = false
        parameters.print_progress = false
        parameters.print_realtime = false
        parameters.print_timestamps = false
        parameters.translate = false
        parameters.no_context = true
        parameters.carry_initial_prompt = prompt != nil
        parameters.vad = true
        let status = code.withCString { language in
            vadModelURL.path.withCString { vadPath in
                withOptionalCString(prompt) { promptPointer in
                    parameters.language = language
                    parameters.vad_model_path = vadPath
                    parameters.initial_prompt = promptPointer
                    return whisper_full(context, parameters, samples16k, Int32(samples16k.count))
                }
            }
        }
        guard status == 0 else { throw WhisperError.transcriptionFailed(status: status) }
        let detected = whisper_lang_str(whisper_full_lang_id(context)).map { String(cString: $0) }
        let segments = (0..<whisper_full_n_segments(context)).map { index in
            TimedText(
                startMs: Int(whisper_full_get_segment_t0(context, index)) * 10,
                endMs: Int(whisper_full_get_segment_t1(context, index)) * 10,
                text: String(cString: whisper_full_get_segment_text(context, index))
            )
        }
        return Transcription(segments: segments, language: detected)
    }

    /// `ggml-large-v3-turbo-q8_0.bin` becomes `large-v3-turbo-q8_0`.
    private static func name(of modelURL: URL) -> String {
        let name = modelURL.deletingPathExtension().lastPathComponent
        return name.hasPrefix("ggml-") ? String(name.dropFirst("ggml-".count)) : name
    }
}

private func withOptionalCString<Result>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> Result) -> Result {
    guard let string else { return body(nil) }
    return string.withCString(body)
}
