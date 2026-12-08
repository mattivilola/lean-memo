// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import BakeoffCore
import FluidAudio
import Foundation

/// How a model is obtained.
enum ModelSource {
    /// One file at a URL with a known SHA-256.
    case file(url: URL, sha256: String)
    /// A WhisperKit variant from `argmaxinc/whisperkit-coreml`.
    case whisperKit(variant: String)
    /// A FluidAudio Parakeet bundle.
    case parakeet(AsrModelVersion)
    /// A Hugging Face checkpoint that must be converted by hand first.
    case conversion
}

struct EngineSpec {
    let id: String
    let title: String
    let runtime: String
    let license: String
    /// Path relative to the models directory.
    let location: String
    let source: ModelSource
    /// Approximate size in bytes, for display only.
    let approximateBytes: Int64

    static let whisperKitVariant = "openai_whisper-large-v3-v20240930_turbo"
    static let whisperKitRepository = "argmaxinc/whisperkit-coreml"

    static let all: [EngineSpec] = [
        EngineSpec(
            id: "A", title: "Whisper large-v3-turbo q8_0", runtime: "whisper.cpp (Metal)", license: "MIT",
            location: "ggml-large-v3-turbo-q8_0.bin",
            source: .file(
                url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q8_0.bin")!,
                sha256: "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1"),
            approximateBytes: 874_188_075),
        EngineSpec(
            id: "B", title: "Whisper large-v3-turbo", runtime: "WhisperKit (Core ML)", license: "MIT",
            location: "whisperkit/models/\(whisperKitRepository)/\(whisperKitVariant)",
            source: .whisperKit(variant: whisperKitVariant), approximateBytes: 1_638_464_446),
        EngineSpec(
            id: "C", title: "GAIK whisper-large-v3-fi-dialects", runtime: "whisper.cpp (Metal)", license: "Apache-2.0",
            location: "ggml-gaik-whisper-large-v3-fi-dialects.bin", source: .conversion, approximateBytes: 3_087_130_976),
        EngineSpec(
            id: "D", title: "Finnish-NLP whisper-large-finnish-v3", runtime: "whisper.cpp (Metal)", license: "Apache-2.0",
            location: "ggml-model-fi-large-v3.bin",
            source: .file(
                url: URL(string: "https://huggingface.co/Finnish-NLP/Finnish-finetuned-whisper-models-ggml-format/resolve/main/ggml-model-fi-large-v3.bin")!,
                sha256: "89536e66c7b521189b55cd010c71faf50c447d281a38cf3f6ba616a5f4b78d2e"),
            approximateBytes: 3_095_033_483),
        EngineSpec(
            id: "E", title: "Parakeet TDT 0.6B v3", runtime: "FluidAudio (Core ML)", license: "CC-BY-4.0",
            location: "parakeet-tdt-0.6b-v3", source: .parakeet(.v3), approximateBytes: 500_000_000),
        EngineSpec(
            id: "F", title: "Parakeet Ultra", runtime: "FluidAudio (Core ML)", license: "CC-BY-4.0",
            location: "parakeet-ultra", source: .parakeet(.ultra), approximateBytes: 650_000_000),
    ]

    static func find(_ id: String) throws -> EngineSpec {
        guard let spec = all.first(where: { $0.id == id.uppercased() }) else {
            throw ToolError("unknown engine '\(id)'; engines are \(all.map(\.id).joined(separator: ", "))")
        }
        return spec
    }

    /// The command that fetches this model.
    var fetchCommand: String {
        if case .conversion = source { return "convert by hand, see README.md (Engine C)" }
        return "bakeoff fetch \(id)"
    }
}

/// Where each engine's model is looked up: the default location, or a path given with `--model ID=PATH`.
struct ModelLocator {
    let modelsDirectory: URL
    let overrides: [String: URL]

    init(modelsDirectory: URL, overrides: [String]) throws {
        self.modelsDirectory = modelsDirectory
        var parsed: [String: URL] = [:]
        for entry in overrides {
            let parts = entry.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { throw ToolError("--model expects ID=PATH, got '\(entry)'") }
            parsed[try EngineSpec.find(parts[0]).id] = URL(fileURLWithPath: (parts[1] as NSString).expandingTildeInPath)
        }
        self.overrides = parsed
    }

    func url(for spec: EngineSpec) -> URL {
        overrides[spec.id] ?? modelsDirectory.appendingPathComponent(spec.location)
    }

    func isPresent(_ spec: EngineSpec) -> Bool {
        let url = url(for: spec)
        switch spec.source {
        case .whisperKit:
            return FileManager.default.fileExists(atPath: url.appendingPathComponent("AudioEncoder.mlmodelc").path)
        case .parakeet(let version):
            return AsrModels.modelsExist(at: url, version: version)
        case .file, .conversion:
            return FileManager.default.fileExists(atPath: url.path)
        }
    }
}
