// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing

@testable import BakeoffCore

struct ReportTests {
    private static func file(
        _ name: String, errors: Int, of words: Int = 100, audio: Double = 600, wall: Double = 60
    ) -> FileResult {
        FileResult(
            name: name, audioSeconds: audio, wallSeconds: wall, segmentCount: 10,
            wer: ErrorCounts(substitutions: errors, referenceLength: words),
            cer: ErrorCounts(substitutions: errors, referenceLength: words * 5),
            terms: TermScore(expected: 4, found: 3), silenceWords: 2, timestampsUsable: true)
    }

    /// An engine whose WER over two files is `errors`/200 and whose speed is `speed` times real time.
    private static func engine(
        _ id: String, errors: Int, speed: Double, memoryGiB: Double = 2, status: EngineStatus = .ok
    ) -> EngineResult {
        let wall = 600 / speed
        return EngineResult(
            id: id, title: "Engine \(id)", status: status, detail: status == .ok ? nil : "no model",
            modelPath: "/models/\(id)", modelDigest: String(repeating: "ab", count: 32), modelBytes: 1000,
            loadSeconds: 3, peakResidentBytes: Int64(memoryGiB * Double(1 << 30)), peakFootprintBytes: 0,
            files: status == .ok
                ? [Self.file("one", errors: errors / 2, wall: wall), Self.file("two", errors: errors - errors / 2, wall: wall)]
                : [])
    }

    private static func results(_ engines: [EngineResult], files: Int = 3, audio: Double = 1800) -> ResultsFile {
        ResultsFile(
            metadata: RunMetadata(
                toolVersion: "test", date: "2026-01-01T00:00:00Z", machineModel: "Mac1,1", osVersion: "27.0.0",
                channel: "mix", dataset: "data", fileNames: ["one", "two", "three"].prefix(files).map { $0 }, totalAudioSeconds: audio),
            engines: engines)
    }

    @Test func defaultStaysWhenNobodyIsMuchBetter() {
        let decision = Self.results([
            Self.engine("A", errors: 40, speed: 20), Self.engine("B", errors: 44, speed: 8),
            Self.engine("D", errors: 36, speed: 6),  // 10 % better only
        ]).decision
        #expect(decision.defaultEngine == "A")
        #expect(decision.finnishPlus == nil)
    }

    @Test func betterTurboRuntimeIsTheReference() {
        let decision = Self.results([Self.engine("A", errors: 44, speed: 20), Self.engine("B", errors: 40, speed: 8)]).decision
        #expect(decision.defaultEngine == "B")
    }

    @Test func finnishModelWinsWithFifteenPercentGain() {
        let decision = Self.results([
            Self.engine("A", errors: 40, speed: 20), Self.engine("C", errors: 34, speed: 5),
            Self.engine("D", errors: 30, speed: 5),
        ]).decision
        #expect(decision.finnishPlus == "D")
        #expect(decision.defaultEngine == "D")
    }

    @Test func exactlyFifteenPercentQualifies() {
        let decision = Self.results([Self.engine("A", errors: 40, speed: 20), Self.engine("D", errors: 34, speed: 5)]).decision
        #expect(decision.finnishPlus == "D")
    }

    @Test func slowOrHungryModelDoesNotReplaceTurbo() {
        let slow = Self.results([Self.engine("A", errors: 40, speed: 20), Self.engine("D", errors: 20, speed: 0.5)]).decision
        #expect(slow.defaultEngine == "A")
        #expect(slow.finnishPlus == nil)
        let hungry = Self.results([
            Self.engine("A", errors: 40, speed: 20), Self.engine("D", errors: 20, speed: 5, memoryGiB: 12),
        ]).decision
        #expect(hungry.defaultEngine == "A")
    }

    @Test func parakeetBecomesLivePreviewWhenFastAndCloseInWER() {
        let decision = Self.results([Self.engine("A", errors: 40, speed: 20), Self.engine("E", errors: 50, speed: 100)]).decision
        #expect(decision.livePreview == "E")
        #expect(decision.defaultEngine == "A")
    }

    @Test func parakeetFailsPreviewWhenNotFastEnough() {
        let decision = Self.results([Self.engine("A", errors: 40, speed: 20), Self.engine("E", errors: 40, speed: 99)]).decision
        #expect(decision.livePreview == nil)
    }

    @Test func parakeetFailsPreviewWhenWERIsTooFarOff() {
        // 20 % vs 31 % WER: eleven points apart.
        let decision = Self.results([Self.engine("A", errors: 40, speed: 20), Self.engine("E", errors: 62, speed: 200)]).decision
        #expect(decision.livePreview == nil)
    }

    @Test func parakeetCanBeBothDefaultAndPreview() {
        let decision = Self.results([Self.engine("A", errors: 40, speed: 20), Self.engine("F", errors: 20, speed: 200)]).decision
        #expect(decision.defaultEngine == "F")
        #expect(decision.livePreview == "F")
    }

    @Test func skippedEnginesAreIgnored() {
        let decision = Self.results([
            Self.engine("A", errors: 40, speed: 20), Self.engine("D", errors: 0, speed: 0, status: .skipped),
        ]).decision
        #expect(decision.defaultEngine == "A")
        #expect(decision.finnishPlus == nil)
    }

    @Test func undeterminedWithoutTurbo() {
        let decision = Self.results([Self.engine("D", errors: 10, speed: 5)]).decision
        #expect(decision.defaultEngine == nil)
        #expect(decision.checks.count == 1)
    }

    @Test func datasetSizeLimits() {
        let engines = [Self.engine("A", errors: 40, speed: 20)]
        #expect(Self.results(engines, files: 3, audio: 1200).decision.datasetSufficient)
        #expect(!Self.results(engines, files: 2, audio: 1800).decision.datasetSufficient)
        #expect(!Self.results(engines, files: 3, audio: 1199).decision.datasetSufficient)
    }

    @Test func reportContainsTablesAndDecision() {
        let report = ReportWriter.markdown(
            Self.results([
                Self.engine("A", errors: 40, speed: 20), Self.engine("D", errors: 0, speed: 0, status: .skipped),
                Self.engine("E", errors: 50, speed: 100),
            ]))
        for heading in [
            "## Word error rate", "## Character error rate", "## Term accuracy", "## Speed", "## Words invented in silence",
            "## Model load time", "## Peak memory", "## Timestamps usable", "## Decision rule",
        ] {
            #expect(report.contains(heading))
        }
        #expect(report.contains("| A | 20.0 % | 20.0 % | - | 20.0 % |"))
        #expect(report.contains("| A | 20.0x | 20.0x | - | 20.0x |"))
        #expect(report.contains("skipped: no model"))
        #expect(report.contains("**Live-preview engine:** E"))
        #expect(!report.contains("too small"))
    }

    @Test func reportWarnsAboutSmallDataset() {
        let report = ReportWriter.markdown(Self.results([Self.engine("A", errors: 40, speed: 20)], files: 2, audio: 300))
        #expect(report.contains("too small to support a decision"))
    }

    @Test func resultsRoundTripThroughJSON() throws {
        let results = Self.results([Self.engine("A", errors: 40, speed: 20)])
        let decoded = try JSONDecoder().decode(ResultsFile.self, from: JSONEncoder().encode(results))
        #expect(decoded == results)
    }
}
