// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore

public typealias TranscriptTrack = Segment.Track

/// One piece of transcribed speech. Times are milliseconds from the start of the audio file.
public struct TranscriptSegment: Codable, Sendable, Equatable {
    public var track: TranscriptTrack
    public var startMs: Int
    public var endMs: Int
    public var text: String
    /// ISO 639-1 code of the language the engine detected or was told to use.
    public var language: String?

    public init(track: TranscriptTrack, startMs: Int, endMs: Int, text: String, language: String?) {
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.language = language
    }
}

/// Encoded as a single string: an ISO 639-1 code, or `auto`.
public enum LanguageChoice: Sendable, Equatable, Codable {
    case auto
    case fixed(String)

    private static let autoValue = "auto"

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = value == Self.autoValue ? .auto : .fixed(value)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .auto: try container.encode(Self.autoValue)
        case .fixed(let code): try container.encode(code)
        }
    }
}

/// Text with times relative to the start of the buffer that was transcribed.
public struct TimedText: Sendable, Equatable {
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public init(startMs: Int, endMs: Int, text: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }
}

public struct Transcription: Sendable, Equatable {
    public var segments: [TimedText]
    /// ISO 639-1 code of the language the engine settled on, if it reports one.
    public var language: String?

    public init(segments: [TimedText], language: String?) {
        self.segments = segments
        self.language = language
    }
}

/// Any speech engine that returns timed text for a 16 kHz mono buffer.
public protocol Transcriber: Sendable {
    /// Names the model in the stored transcript.
    var modelName: String { get }
    /// Loads the model. Calling it again once the engine is ready does nothing.
    func prepare() async throws
    func transcribe(samples16k: [Float], language: LanguageChoice, prompt: String?) async throws -> Transcription
}
