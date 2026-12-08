// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import ArgumentParser
import BakeoffCore
import Foundation

/// What `bakeoff run` hands to the child process of one engine.
struct ChildJob: Codable {
    struct Item: Codable {
        var name: String
        /// Raw little-endian Float32 samples, 16 kHz mono.
        var samplesPath: String
        var language: LanguageHint
    }

    var engineID: String
    var modelPath: String
    var items: [Item]
}

/// What the child writes back. It is rewritten after every file, so a crash keeps earlier results.
struct ChildOutput: Codable {
    struct File: Codable {
        var name: String
        var wallSeconds: Double
        var segments: [Segment]
        var error: String?
    }

    var loadSeconds: Double?
    var loadError: String?
    var peakResidentBytes: Int64
    var peakFootprintBytes: Int64
    var files: [File]
}

enum SampleFile {
    static func write(_ samples: [Float], to url: URL) throws {
        try samples.withUnsafeBufferPointer { try Data(buffer: $0).write(to: url) }
    }

    static func read(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}

/// Internal command: runs one engine over all files of a job in this process.
struct RunOne: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "run-one", abstract: "Runs one engine over a job file (used by `run`).", shouldDisplay: false)

    @Option(help: "Job JSON written by `run`.") var job: String
    @Option(help: "Where to write the output JSON.") var output: String

    func run() async throws {
        let job = try JSONDecoder().decode(ChildJob.self, from: Data(contentsOf: URL(fileURLWithPath: job)))
        let outputURL = URL(fileURLWithPath: output)
        var result = ChildOutput(loadSeconds: nil, loadError: nil, peakResidentBytes: 0, peakFootprintBytes: 0, files: [])
        func save() throws {
            result.peakResidentBytes = MachineInfo.peakResidentBytes
            result.peakFootprintBytes = MachineInfo.peakFootprintBytes
            try JSONEncoder().encode(result).write(to: outputURL)
        }

        let spec = try EngineSpec.find(job.engineID)
        let engine = Engines.make(spec, modelURL: URL(fileURLWithPath: job.modelPath))
        let clock = ContinuousClock()
        do {
            let loadTime = try await clock.measure { try await engine.prepare() }
            result.loadSeconds = loadTime.seconds
        } catch {
            result.loadError = "\(error)"
            try save()
            return
        }
        for item in job.items {
            do {
                let samples = try SampleFile.read(URL(fileURLWithPath: item.samplesPath))
                var segments: [Segment] = []
                let duration = try await clock.measure {
                    segments = try await engine.transcribe(samples16k: samples, language: item.language)
                }
                result.files.append(.init(name: item.name, wallSeconds: duration.seconds, segments: segments, error: nil))
            } catch {
                result.files.append(.init(name: item.name, wallSeconds: 0, segments: [], error: "\(error)"))
            }
            try save()
        }
        try save()
    }
}

extension Duration {
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
