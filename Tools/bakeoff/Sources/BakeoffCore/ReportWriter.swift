// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Renders `report.md` from the measured numbers.
public enum ReportWriter {
    public static func markdown(_ results: ResultsFile) -> String {
        let metadata = results.metadata
        let engines = results.engines
        let ran = engines.filter { $0.status == .ok }
        var out = "# Lean Memo transcription bake-off\n\n"
        out += "- Tool version: \(metadata.toolVersion)\n"
        out += "- Date: \(metadata.date)\n"
        out += "- Machine: \(metadata.machineModel), macOS \(metadata.osVersion)\n"
        out += "- Dataset: `\(metadata.dataset)`, \(metadata.fileNames.count) file(s), "
        out += "\(String(format: "%.1f", metadata.totalAudioSeconds / 60)) minutes, channel `\(metadata.channel)`\n\n"
        if !results.decision.datasetSufficient {
            out += "> **The dataset is too small to support a decision.** A decision needs at least "
            out += "\(Decision.minimumFiles) files and \(Int(Decision.minimumAudioSeconds / 60)) minutes of audio in total. "
            out += "The numbers below only show that the tool works.\n\n"
        }

        out += "## Engines\n\n"
        out += table(
            header: ["Engine", "Status", "Model", "SHA-256"],
            rows: engines.map { engine in
                [
                    "\(engine.id) \(engine.title)", engine.detail.map { "\(engine.status.rawValue): \($0)" } ?? engine.status.rawValue,
                    engine.modelPath.map { "`\($0)`" } ?? "-", engine.modelDigest.map { "`\($0.prefix(16))...`" } ?? "-",
                ]
            })

        let names = metadata.fileNames
        func perFile(_ title: String, note: String? = nil, cell: (FileResult) -> String, total: (EngineTotals) -> String) {
            out += "## \(title)\n\n"
            if let note { out += "\(note)\n\n" }
            out += table(
                header: ["Engine"] + names + ["All"],
                rows: ran.map { engine in
                    let cells = names.map { name in engine.files.first { $0.name == name }.map(cell) ?? "-" }
                    return ["\(engine.id)"] + cells + [engine.totals.map(total) ?? "-"]
                })
        }
        func perEngine(_ title: String, note: String? = nil, value: (EngineResult) -> String) {
            out += "## \(title)\n\n"
            if let note { out += "\(note)\n\n" }
            out += table(header: ["Engine", title], rows: ran.map { ["\($0.id)", value($0)] })
        }
        func percent(_ value: Double) -> String { String(format: "%.1f %%", value * 100) }
        func counts(_ errors: ErrorCounts) -> String { "\(errors.substitutions) / \(errors.deletions) / \(errors.insertions)" }

        perFile("Word error rate", note: "Lower is better. All = total edits over total reference words.",
            cell: { percent($0.wer.rate) }, total: { percent($0.wer.rate) })
        perFile("Character error rate", note: "Lower is better. Spaces are removed before comparing.",
            cell: { percent($0.cer.rate) }, total: { percent($0.cer.rate) })
        perFile("Word errors: substitutions / deletions / insertions",
            cell: { counts($0.wer) }, total: { counts($0.wer) })
        perFile("Character errors: substitutions / deletions / insertions",
            cell: { counts($0.cer) }, total: { counts($0.cer) })
        perFile("Term accuracy", note: "Share of expected term occurrences found exactly. `-` means no terms file or no term in the reference.",
            cell: { $0.terms?.rate.map(percent) ?? "-" }, total: { $0.terms?.rate.map(percent) ?? "-" })
        perFile("Speed", note: "Audio seconds per wall second, model load excluded. Higher is better.",
            cell: { String(format: "%.1fx", $0.realTimeFactor) }, total: { String(format: "%.1fx", $0.realTimeFactor) })
        perFile("Words invented in silence", note: "Hypothesis words in segments that lie entirely inside a silent span of 2 s or more. Lower is better.",
            cell: { "\($0.silenceWords)" }, total: { "\($0.silenceWords)" })
        perEngine("Model load time", note: "Seconds, including a warm-up run.",
            value: { $0.loadSeconds.map { String(format: "%.1f s", $0) } ?? "-" })
        out += "## Peak memory\n\n"
        out += "Peak of the engine's process. Resident size counts pages in RAM; the physical footprint also counts memory "
        out += "mapped for Core ML and Metal. The decision rule uses the larger of the two.\n\n"
        func gibibytes(_ bytes: Int64?) -> String { bytes.map { String(format: "%.2f GiB", Double($0) / Double(1 << 30)) } ?? "-" }
        out += table(
            header: ["Engine", "Peak resident size", "Peak physical footprint"],
            rows: ran.map { ["\($0.id)", gibibytes($0.peakResidentBytes), gibibytes($0.peakFootprintBytes)] })
        perEngine("Timestamps usable", note: "Segments have non-decreasing starts and lie inside the audio, on every file.",
            value: { $0.totals?.timestampsUsable == true ? "yes" : "no" })

        out += "## Decision rule\n\n"
        out += "> The default stays Whisper large-v3-turbo (A or B, whichever is better) unless another model is at least 15 % "
        out += "relatively better in WER on this dataset at acceptable speed and memory. Parakeet (E or F) becomes the "
        out += "live-preview engine if it is at least 5 times faster than turbo and its WER is within 5 absolute points of turbo. "
        out += "\"Finnish+\" is whichever of C or D wins by the first rule.\n\n"
        let thresholds = results.decision.thresholds
        out += "\"Acceptable\" is read as at least \(String(format: "%.1f", thresholds.minimumRealTimeFactor))x real time "
        out += "and at most \(String(format: "%.1f", Double(thresholds.maximumPeakResidentBytes) / Double(1 << 30))) GiB peak memory.\n\n"
        for check in results.decision.checks { out += "- \(check)\n" }
        out += "\n"
        let decision = results.decision
        out += "**Default engine:** \(decision.defaultEngine.map { "\($0)" } ?? "undetermined")\n\n"
        out += "**Finnish+:** \(decision.finnishPlus ?? "none qualifies")\n\n"
        out += "**Live-preview engine:** \(decision.livePreview ?? "none qualifies")\n"
        if !decision.datasetSufficient {
            out += "\nThe dataset is too small, so this outcome is not a recommendation.\n"
        }
        return out
    }

    private static func table(header: [String], rows: [[String]]) -> String {
        guard !rows.isEmpty else { return "No engine produced results.\n\n" }
        var text = "| " + header.joined(separator: " | ") + " |\n"
        text += "|" + header.map { _ in " --- " }.joined(separator: "|") + "|\n"
        for row in rows { text += "| " + row.joined(separator: " | ") + " |\n" }
        return text + "\n"
    }
}
