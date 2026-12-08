// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Metrics of one engine on one file.
public struct FileResult: Codable, Equatable, Sendable {
    public var name: String
    public var audioSeconds: Double
    public var wallSeconds: Double
    public var segmentCount: Int
    public var wer: ErrorCounts
    public var cer: ErrorCounts
    public var terms: TermScore?
    public var silenceWords: Int
    public var timestampsUsable: Bool

    public init(
        name: String, audioSeconds: Double, wallSeconds: Double, segmentCount: Int, wer: ErrorCounts,
        cer: ErrorCounts, terms: TermScore?, silenceWords: Int, timestampsUsable: Bool
    ) {
        self.name = name
        self.audioSeconds = audioSeconds
        self.wallSeconds = wallSeconds
        self.segmentCount = segmentCount
        self.wer = wer
        self.cer = cer
        self.terms = terms
        self.silenceWords = silenceWords
        self.timestampsUsable = timestampsUsable
    }

    /// Audio seconds per wall second.
    public var realTimeFactor: Double { wallSeconds > 0 ? audioSeconds / wallSeconds : 0 }
}

/// Metrics of one engine summed over all files.
public struct EngineTotals: Codable, Equatable, Sendable {
    public var audioSeconds: Double
    public var wallSeconds: Double
    public var wer: ErrorCounts
    public var cer: ErrorCounts
    public var terms: TermScore?
    public var silenceWords: Int
    public var timestampsUsable: Bool

    public init(files: [FileResult]) {
        audioSeconds = files.reduce(0) { $0 + $1.audioSeconds }
        wallSeconds = files.reduce(0) { $0 + $1.wallSeconds }
        wer = files.reduce(ErrorCounts()) { $0 + $1.wer }
        cer = files.reduce(ErrorCounts()) { $0 + $1.cer }
        let scores = files.compactMap(\.terms)
        terms = scores.isEmpty ? nil : scores.reduce(TermScore(expected: 0, found: 0), +)
        silenceWords = files.reduce(0) { $0 + $1.silenceWords }
        timestampsUsable = files.allSatisfy(\.timestampsUsable)
    }

    public var realTimeFactor: Double { wallSeconds > 0 ? audioSeconds / wallSeconds : 0 }
}

public enum EngineStatus: String, Codable, Sendable {
    /// Ran on every file.
    case ok
    /// Model not present on disk.
    case skipped
    /// Crashed, or failed on at least one file.
    case failed
}

public struct EngineResult: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var status: EngineStatus
    public var detail: String?
    public var modelPath: String?
    public var modelDigest: String?
    public var modelBytes: Int64?
    public var loadSeconds: Double?
    public var peakResidentBytes: Int64?
    public var peakFootprintBytes: Int64?
    public var files: [FileResult]
    public var totals: EngineTotals?

    /// The larger of the peak resident size and the peak physical footprint.
    public var peakMemoryBytes: Int64? {
        guard peakResidentBytes != nil || peakFootprintBytes != nil else { return nil }
        return max(peakResidentBytes ?? 0, peakFootprintBytes ?? 0)
    }

    public init(
        id: String, title: String, status: EngineStatus, detail: String? = nil, modelPath: String? = nil,
        modelDigest: String? = nil, modelBytes: Int64? = nil, loadSeconds: Double? = nil,
        peakResidentBytes: Int64? = nil, peakFootprintBytes: Int64? = nil, files: [FileResult] = []
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.detail = detail
        self.modelPath = modelPath
        self.modelDigest = modelDigest
        self.modelBytes = modelBytes
        self.loadSeconds = loadSeconds
        self.peakResidentBytes = peakResidentBytes
        self.peakFootprintBytes = peakFootprintBytes
        self.files = files
        self.totals = status == .ok ? EngineTotals(files: files) : nil
    }
}

public struct RunMetadata: Codable, Equatable, Sendable {
    public var toolVersion: String
    public var date: String
    public var machineModel: String
    public var osVersion: String
    public var channel: String
    public var dataset: String
    public var fileNames: [String]
    public var totalAudioSeconds: Double

    public init(
        toolVersion: String, date: String, machineModel: String, osVersion: String, channel: String,
        dataset: String, fileNames: [String], totalAudioSeconds: Double
    ) {
        self.toolVersion = toolVersion
        self.date = date
        self.machineModel = machineModel
        self.osVersion = osVersion
        self.channel = channel
        self.dataset = dataset
        self.fileNames = fileNames
        self.totalAudioSeconds = totalAudioSeconds
    }
}

public struct ResultsFile: Codable, Equatable, Sendable {
    public var metadata: RunMetadata
    public var engines: [EngineResult]
    public var decision: Decision

    public init(metadata: RunMetadata, engines: [EngineResult], thresholds: DecisionThresholds = .init()) {
        self.metadata = metadata
        self.engines = engines
        self.decision = Decision.evaluate(
            engines: engines, fileCount: metadata.fileNames.count, totalAudioSeconds: metadata.totalAudioSeconds,
            thresholds: thresholds)
    }
}
