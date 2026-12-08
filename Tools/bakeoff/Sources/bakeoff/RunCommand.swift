// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import ArgumentParser
import BakeoffCore
import Foundation

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Runs the engines over a dataset, each in its own process, and writes results.json and report.md.")

    @Option(help: "Dataset directory with NAME.m4a|wav|caf and NAME.ref.txt pairs.") var dataset: String
    @Option(help: "Comma-separated engine IDs.") var engines = EngineSpec.all.map(\.id).joined(separator: ",")
    @Option(help: "left, right or mix.") var channel: Channel = .mix
    @Option(help: "Language for files without a NAME.lang file: fi, en or auto.") var language: LanguageHint = .auto
    @Option(help: "Output directory. Default: internal/bakeoff/results/<timestamp>.") var out: String?
    @Option(name: .customLong("min-rtf"), help: "Decision rule: minimum real-time factor of a replacement model.")
    var minimumRealTimeFactor = DecisionThresholds().minimumRealTimeFactor
    @Option(name: .customLong("max-memory-gb"), help: "Decision rule: maximum peak memory of a replacement model in GiB.")
    var maximumPeakGiB = Double(DecisionThresholds().maximumPeakResidentBytes) / Double(1 << 30)
    @OptionGroup var options: ModelOptions

    private struct Prepared {
        var item: DatasetItem
        var language: LanguageHint
        var samplesPath: URL
        var audioSeconds: Double
        var silentSpans: [ClosedRange<Double>]
    }

    func run() async throws {
        let selected = try engines.split(separator: ",").map { try EngineSpec.find(String($0)) }
        let locator = try options.locator()
        let data = try Dataset.load(from: URL(fileURLWithPath: (dataset as NSString).expandingTildeInPath))
        for name in data.skipped { print("Skipping \(name): no reference transcript (.ref.txt)") }

        let outputDirectory = try out.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? Workspace.locate().resultsDirectory.appendingPathComponent(Self.timestamp())
        let work = outputDirectory.appendingPathComponent("work")
        let logs = outputDirectory.appendingPathComponent("logs")
        for directory in [work, logs] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }

        print("Decoding \(data.items.count) file(s) to 16 kHz mono (\(channel.rawValue))...")
        var prepared: [Prepared] = []
        for item in data.items {
            let samples = try AudioLoader.load(url: item.audioURL, channel: channel)
            let path = work.appendingPathComponent("\(item.name).f32")
            try SampleFile.write(samples, to: path)
            prepared.append(
                Prepared(
                    item: item, language: item.language ?? language, samplesPath: path,
                    audioSeconds: Double(samples.count) / Double(Silence.sampleRate),
                    silentSpans: Silence.silentSpans(samples: samples)))
        }

        var results: [EngineResult] = []
        for spec in selected {
            guard locator.isPresent(spec) else {
                let detail = "model not found at \(locator.url(for: spec).path); \(spec.fetchCommand)"
                print("\(spec.id): skipped, \(detail)")
                results.append(EngineResult(id: spec.id, title: spec.title, status: .skipped, detail: detail))
                continue
            }
            print("\(spec.id): running \(spec.title)...")
            let result = try await runEngine(
                spec, modelURL: locator.url(for: spec), prepared: prepared, work: work, logs: logs, out: outputDirectory)
            print("\(spec.id): \(result.status.rawValue)\(result.detail.map { ", \($0)" } ?? "")")
            results.append(result)
        }
        for entry in prepared { try? FileManager.default.removeItem(at: entry.samplesPath) }
        for directory in [work] { try? FileManager.default.removeItem(at: directory) }

        var thresholds = DecisionThresholds()
        thresholds.minimumRealTimeFactor = minimumRealTimeFactor
        thresholds.maximumPeakResidentBytes = Int64(maximumPeakGiB * Double(1 << 30))
        let metadata = RunMetadata(
            toolVersion: Bakeoff.version, date: ISO8601DateFormatter().string(from: Date()), machineModel: MachineInfo.model,
            osVersion: MachineInfo.osVersion, channel: channel.rawValue, dataset: dataset,
            fileNames: prepared.map(\.item.name), totalAudioSeconds: prepared.reduce(0) { $0 + $1.audioSeconds })
        let file = ResultsFile(metadata: metadata, engines: results, thresholds: thresholds)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(file).write(to: outputDirectory.appendingPathComponent("results.json"))
        try ReportWriter.markdown(file).write(
            to: outputDirectory.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
        print("Wrote \(outputDirectory.path)/report.md and results.json")
    }

    private func runEngine(
        _ spec: EngineSpec, modelURL: URL, prepared: [Prepared], work: URL, logs: URL, out: URL
    ) async throws -> EngineResult {
        let digest = try FileDigest.digest(of: modelURL)
        let bytes = FileDigest.size(of: modelURL)
        func result(
            _ status: EngineStatus, _ detail: String? = nil, load: Double? = nil, output: ChildOutput? = nil,
            files: [FileResult] = []
        ) -> EngineResult {
            EngineResult(
                id: spec.id, title: spec.title, status: status, detail: detail, modelPath: modelURL.path,
                modelDigest: digest, modelBytes: bytes, loadSeconds: load,
                peakResidentBytes: output?.peakResidentBytes, peakFootprintBytes: output?.peakFootprintBytes, files: files)
        }

        let jobURL = work.appendingPathComponent("job-\(spec.id).json")
        let outputURL = work.appendingPathComponent("output-\(spec.id).json")
        let job = ChildJob(
            engineID: spec.id, modelPath: modelURL.path,
            items: prepared.map { .init(name: $0.item.name, samplesPath: $0.samplesPath.path, language: $0.language) })
        try JSONEncoder().encode(job).write(to: jobURL)
        let logURL = logs.appendingPathComponent("engine-\(spec.id).log")
        let status = try await Self.runChild(arguments: ["run-one", "--job", jobURL.path, "--output", outputURL.path], log: logURL)
        defer {
            try? FileManager.default.removeItem(at: jobURL)
            try? FileManager.default.removeItem(at: outputURL)
        }

        guard let data = try? Data(contentsOf: outputURL), let output = try? JSONDecoder().decode(ChildOutput.self, from: data)
        else {
            return result(.failed, "process exited with status \(status) before reporting, see \(logURL.lastPathComponent)")
        }
        if let loadError = output.loadError { return result(.failed, "model load failed: \(loadError)", output: output) }
        if let failure = output.files.first(where: { $0.error != nil }) {
            return result(.failed, "\(failure.name): \(failure.error ?? "")", load: output.loadSeconds, output: output)
        }
        guard output.files.count == prepared.count else {
            return result(
                .failed, "process exited with status \(status) after \(output.files.count) of \(prepared.count) files, see \(logURL.lastPathComponent)",
                load: output.loadSeconds, output: output)
        }

        var files: [FileResult] = []
        for (entry, file) in zip(prepared, output.files) {
            let hypothesis = file.segments.map(\.text).joined(separator: " ")
            files.append(
                FileResult(
                    name: entry.item.name, audioSeconds: entry.audioSeconds, wallSeconds: file.wallSeconds,
                    segmentCount: file.segments.count,
                    wer: ErrorRates.wordErrors(reference: entry.item.reference, hypothesis: hypothesis),
                    cer: ErrorRates.characterErrors(reference: entry.item.reference, hypothesis: hypothesis),
                    terms: entry.item.terms.isEmpty
                        ? nil : TermAccuracy.score(terms: entry.item.terms, reference: entry.item.reference, hypothesis: hypothesis),
                    silenceWords: Silence.wordsInSilence(segments: file.segments, spans: entry.silentSpans),
                    timestampsUsable: Silence.timestampsUsable(segments: file.segments, duration: entry.audioSeconds)))
            try file.segments.map(\.text).joined(separator: "\n").appending("\n").write(
                to: out.appendingPathComponent("\(entry.item.name).\(spec.id).txt"), atomically: true, encoding: .utf8)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(file.segments).write(to: out.appendingPathComponent("\(entry.item.name).\(spec.id).json"))
        }
        return result(.ok, load: output.loadSeconds, output: output, files: files)
    }

    /// Runs this executable again with `arguments`, with output going to `log`. Returns the exit status.
    private static func runChild(arguments: [String], log: URL) async throws -> Int32 {
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = handle
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
