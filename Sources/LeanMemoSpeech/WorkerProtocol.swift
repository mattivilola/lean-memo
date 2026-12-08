// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// What the app sends the worker: one JSON object on one line.
public struct WorkerJob: Codable, Sendable, Equatable {
    public var audioPath: String
    public var modelPath: String
    public var vadModelPath: String
    public var language: LanguageChoice
    public var prompt: String?

    public init(audioPath: String, modelPath: String, vadModelPath: String, language: LanguageChoice, prompt: String?) {
        self.audioPath = audioPath
        self.modelPath = modelPath
        self.vadModelPath = vadModelPath
        self.language = language
        self.prompt = prompt
    }
}

/// What the worker answers: one JSON object per line. A run ends with exactly one `finished` or `failed`.
public enum WorkerEvent: Codable, Sendable, Equatable {
    case progress(fraction: Double)
    case finished(segments: [TranscriptSegment], language: String?, model: String, audioDurationMs: Int, elapsedMs: Int)
    case failed(message: String)
}

/// Line-delimited JSON, the framing of both directions of the worker protocol.
public enum WorkerCodec {
    public static func line<Value: Encodable>(_ value: Value) throws -> Data {
        var data = try JSONEncoder().encode(value)
        data.append(0x0A)
        return data
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from line: Data) throws -> Value {
        try JSONDecoder().decode(type, from: line)
    }
}
