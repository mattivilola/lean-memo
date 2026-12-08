// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import ArgumentParser
import BakeoffCore
import FluidAudio
import Foundation
import os
import WhisperKit

struct Fetch: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Downloads the model of one engine into the models directory.")

    @Argument(help: "Engine ID: A, B, D, E or F. C must be converted by hand.") var engine: String
    @OptionGroup var options: ModelOptions

    func run() async throws {
        let spec = try EngineSpec.find(engine)
        let locator = try options.locator()
        let target = locator.modelsDirectory.appendingPathComponent(spec.location)
        try FileManager.default.createDirectory(at: locator.modelsDirectory, withIntermediateDirectories: true)
        switch spec.source {
        case .conversion:
            throw ToolError("engine \(spec.id) has no ready-made ggml file. Convert it as described in README.md, then pass --model \(spec.id)=PATH.")
        case .file(let url, let sha256):
            try await Self.fetchFile(from: url, to: target, sha256: sha256)
        case .whisperKit(let variant):
            let base = locator.modelsDirectory.appendingPathComponent("whisperkit")
            let folder = try await WhisperKit.download(
                variant: variant, downloadBase: base, from: EngineSpec.whisperKitRepository,
                progressCallback: { Self.progress($0.fractionCompleted) })
            print()
            guard folder.standardizedFileURL.path == target.standardizedFileURL.path else {
                throw ToolError("WhisperKit stored the model at \(folder.path), expected \(target.path)")
            }
        case .parakeet(let version):
            _ = try await AsrModels.download(to: target, version: version)
        }
        guard locator.isPresent(spec) else { throw ToolError("download finished but the model is not usable at \(target.path)") }
        print("\(spec.id): \(Models.format(FileDigest.size(of: target))) at \(target.path)")
        print("SHA-256: \(try FileDigest.digest(of: target))")
    }

    private static func fetchFile(from url: URL, to target: URL, sha256 expected: String) async throws {
        if FileManager.default.fileExists(atPath: target.path), try FileDigest.sha256(of: target) == expected {
            print("Already downloaded and verified.")
            return
        }
        print("Downloading \(url.absoluteString)")
        let (temporary, response) = try await URLSession.shared.download(from: url, delegate: ProgressDelegate())
        print()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: temporary)
            throw ToolError("download failed: \(response)")
        }
        let actual = try FileDigest.sha256(of: temporary)
        guard actual == expected else {
            try? FileManager.default.removeItem(at: temporary)
            throw ToolError("SHA-256 mismatch: expected \(expected), got \(actual)")
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    /// Prints progress in steps of 5 percent, because downloads report far more often than that.
    fileprivate static func progress(_ fraction: Double) {
        let step = Int(fraction * 20)
        let isNew = lastStep.withLock { last in
            defer { last = step }
            return step != last
        }
        if isNew { FileHandle.standardError.write(Data("\r  \(step * 5) %".utf8)) }
    }

    private static let lastStep = OSAllocatedUnfairLock(initialState: -1)
}

private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        Fetch.progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }
}
