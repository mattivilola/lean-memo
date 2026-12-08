// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import ArgumentParser
import BakeoffCore
import Foundation

struct Draft: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Writes a first-pass transcript for you to hand-correct into a reference.")

    @Option(help: "Engine ID.") var engine: String
    @Option(help: "Audio file (m4a, wav or caf).") var audio: String
    @Option(help: "Output file, normally NAME.ref.txt.") var out: String
    @Option(help: "left, right or mix.") var channel: Channel = .mix
    @Option(help: "fi, en or auto.") var language: LanguageHint = .auto
    @OptionGroup var options: ModelOptions

    func run() async throws {
        let spec = try EngineSpec.find(engine)
        let locator = try options.locator()
        guard locator.isPresent(spec) else {
            throw ToolError("model for engine \(spec.id) is not present; run `\(spec.fetchCommand)` or pass --model \(spec.id)=PATH")
        }
        FileHandle.standardError.write(Data("""
            WARNING: a reference drafted from one engine is biased toward that engine, which will then look better than the others.
            Check and correct every line of the draft against the audio before using it as a reference.

            """.utf8))
        let samples = try AudioLoader.load(url: URL(fileURLWithPath: audio), channel: channel)
        let transcriber = Engines.make(spec, modelURL: locator.url(for: spec))
        try await transcriber.prepare()
        let segments = try await transcriber.transcribe(samples16k: samples, language: language)
        let text = segments.map(\.text).joined(separator: "\n") + "\n"
        try text.write(to: URL(fileURLWithPath: out), atomically: true, encoding: .utf8)
        print("Wrote \(segments.count) segments to \(out)")
    }
}
