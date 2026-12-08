// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoSpeech

@Suite struct WorkerProtocolTests {
    private func roundTrip<Value: Codable & Equatable>(_ value: Value) throws -> Value {
        try WorkerCodec.decode(Value.self, from: WorkerCodec.line(value))
    }

    @Test func jobRoundTrips() throws {
        let jobs = [
            WorkerJob(audioPath: "/a/b.m4a", modelPath: "/m.bin", vadModelPath: "/v.bin", language: .auto, prompt: nil),
            WorkerJob(audioPath: "/ä/ö \"q\".m4a", modelPath: "/m.bin", vadModelPath: "/v.bin", language: .fixed("fi"), prompt: "Mikko, Nokia\nSiemens")
        ]
        for job in jobs { #expect(try roundTrip(job) == job) }
    }

    @Test func languageIsAPlainString() throws {
        #expect(String(decoding: try JSONEncoder().encode(["l": LanguageChoice.auto]), as: UTF8.self) == #"{"l":"auto"}"#)
        #expect(String(decoding: try JSONEncoder().encode(["l": LanguageChoice.fixed("fi")]), as: UTF8.self) == #"{"l":"fi"}"#)
    }

    @Test func handWrittenJobFileDecodes() throws {
        let json = #"{"audioPath":"/a.m4a","modelPath":"/m","vadModelPath":"/v","language":"en"}"#
        let job = try WorkerCodec.decode(WorkerJob.self, from: Data(json.utf8))
        #expect(job.language == .fixed("en"))
        #expect(job.prompt == nil)
    }

    @Test func eventsRoundTrip() throws {
        let segment = TranscriptSegment(track: .system, startMs: 10, endMs: 20, text: "Hei ä\nö", language: "fi")
        let events: [WorkerEvent] = [
            .progress(fraction: 0.25),
            .finished(segments: [segment], language: "fi", model: "large-v3-turbo-q8_0", audioDurationMs: 1_000, elapsedMs: 500),
            .finished(segments: [], language: nil, model: "m", audioDurationMs: 0, elapsedMs: 0),
            .failed(message: "no \"audio\"")
        ]
        for event in events { #expect(try roundTrip(event) == event) }
    }

    @Test func eachEventIsOneLine() throws {
        let event = WorkerEvent.finished(
            segments: [TranscriptSegment(track: .microphone, startMs: 0, endMs: 1, text: "a\nb", language: nil)],
            language: nil, model: "m", audioDurationMs: 1, elapsedMs: 1
        )
        let line = try WorkerCodec.line(event)
        #expect(line.last == 0x0A)
        #expect(line.dropLast().contains(0x0A) == false)
    }

    @Test func segmentRoundTripsThroughAllLanguages() throws {
        for track in TranscriptTrack.allCases {
            let segment = TranscriptSegment(track: track, startMs: 1, endMs: 2, text: "t", language: nil)
            #expect(try roundTrip(segment) == segment)
        }
    }
}
