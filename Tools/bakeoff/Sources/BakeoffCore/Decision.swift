// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The numbers behind the decision rule. The speed and memory limits are our
/// reading of "acceptable"; the other values come from the rule itself.
public struct DecisionThresholds: Codable, Equatable, Sendable {
    /// Minimum relative WER improvement over turbo to replace it.
    public var relativeWERGain = 0.15
    /// Minimum real-time factor (audio seconds per wall second) for a replacement.
    public var minimumRealTimeFactor = 1.0
    /// Maximum peak memory (resident size or physical footprint, whichever is larger) for a replacement.
    public var maximumPeakResidentBytes: Int64 = 8 << 30
    /// Minimum speed-up over turbo for the live-preview engine.
    public var previewSpeedup = 5.0
    /// Maximum absolute WER difference (0.05 = five points) for the live-preview engine.
    public var previewWERPoints = 0.05

    public init() {}
}

/// The decision rule from the plan, evaluated on measured numbers.
public struct Decision: Codable, Equatable, Sendable {
    /// Minimum dataset for a decision to be supported.
    public static let minimumFiles = 3
    public static let minimumAudioSeconds = 20.0 * 60

    /// Engine that stays or becomes the default; nil when turbo was not measured.
    public var defaultEngine: String?
    /// Winner of C or D by the first rule; nil when neither qualifies.
    public var finnishPlus: String?
    /// Parakeet engine that qualifies as live-preview engine; nil when none does.
    public var livePreview: String?
    public var datasetSufficient: Bool
    /// One line per check, with the numbers used.
    public var checks: [String]
    public var thresholds: DecisionThresholds

    public static func evaluate(
        engines: [EngineResult], fileCount: Int, totalAudioSeconds: Double, thresholds: DecisionThresholds
    ) -> Decision {
        let measured = engines.filter { $0.status == .ok && $0.totals != nil }
        func engine(_ id: String) -> EngineResult? { measured.first { $0.id == id } }
        func wer(_ engine: EngineResult) -> Double { engine.totals?.wer.rate ?? 0 }
        func speed(_ engine: EngineResult) -> Double { engine.totals?.realTimeFactor ?? 0 }
        func percent(_ value: Double) -> String { String(format: "%.1f %%", value * 100) }

        var checks: [String] = []
        let sufficient = fileCount >= minimumFiles && totalAudioSeconds >= minimumAudioSeconds
        var decision = Decision(
            defaultEngine: nil, finnishPlus: nil, livePreview: nil, datasetSufficient: sufficient, checks: [],
            thresholds: thresholds)

        let turbo = ["A", "B"].compactMap(engine).min { wer($0) < wer($1) }
        guard let turbo else {
            checks.append("Neither A nor B produced results, so the rule cannot be evaluated.")
            decision.checks = checks
            return decision
        }
        let turboWER = wer(turbo)
        let turboSpeed = speed(turbo)
        checks.append("Turbo reference: \(turbo.id) with WER \(percent(turboWER)), \(String(format: "%.1f", turboSpeed))x real time.")

        func replacement(_ candidate: EngineResult) -> Bool {
            let candidateWER = wer(candidate)
            let gain = turboWER > 0 ? (turboWER - candidateWER) / turboWER : 0
            let rss = candidate.peakMemoryBytes ?? Int64.max
            let fastEnough = speed(candidate) >= thresholds.minimumRealTimeFactor
            let smallEnough = rss <= thresholds.maximumPeakResidentBytes
            let qualifies = gain >= thresholds.relativeWERGain && fastEnough && smallEnough
            checks.append(
                "\(candidate.id): WER \(percent(candidateWER)), relative gain \(percent(gain)) "
                    + "(need \(percent(thresholds.relativeWERGain))), speed \(String(format: "%.1f", speed(candidate)))x "
                    + "(need \(String(format: "%.1f", thresholds.minimumRealTimeFactor))x), peak memory "
                    + "\(String(format: "%.1f", Double(rss) / Double(1 << 30))) GiB "
                    + "(limit \(String(format: "%.1f", Double(thresholds.maximumPeakResidentBytes) / Double(1 << 30))) GiB): "
                    + (qualifies ? "replaces turbo." : "does not replace turbo."))
            return qualifies
        }
        func best(_ ids: [String]) -> EngineResult? {
            ids.compactMap(engine).filter(replacement).min { wer($0) < wer($1) }
        }

        let finnish = best(["C", "D"])
        let parakeetReplacement = best(["E", "F"])
        decision.finnishPlus = finnish?.id
        let replacements = [finnish, parakeetReplacement].compactMap { $0 }
        decision.defaultEngine = replacements.min { wer($0) < wer($1) }?.id ?? turbo.id

        let preview = ["E", "F"].compactMap(engine).filter { candidate in
            let speedup = turboSpeed > 0 ? speed(candidate) / turboSpeed : 0
            let difference = wer(candidate) - turboWER
            let qualifies = speedup >= thresholds.previewSpeedup && difference <= thresholds.previewWERPoints
            checks.append(
                "\(candidate.id) as live preview: \(String(format: "%.1f", speedup))x faster than \(turbo.id) "
                    + "(need \(String(format: "%.0f", thresholds.previewSpeedup))x), WER difference "
                    + "\(String(format: "%+.1f", difference * 100)) points (limit \(String(format: "%.0f", thresholds.previewWERPoints * 100))): "
                    + (qualifies ? "qualifies." : "does not qualify."))
            return qualifies
        }.min { wer($0) < wer($1) }
        decision.livePreview = preview?.id
        decision.checks = checks
        return decision
    }
}
