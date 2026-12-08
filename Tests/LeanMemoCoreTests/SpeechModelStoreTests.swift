// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization
import Testing
@testable import LeanMemoCore

/// The paths a stub was asked for, in order.
final class RequestLog: Sendable {
    private let paths = Mutex<[String]>([])

    func record(_ path: String) { paths.withLock { $0.append(path) } }
    var all: [String] { paths.withLock { $0 } }
}

/// A speech model of two small files, served from stubbed paths of the allowed host.
struct TestModel {
    let small = testPayload(5_000, seed: 3)
    let large = testPayload(900_000, seed: 11)
    let catalog: SpeechModelCatalog
    let paths: [String]

    init() {
        let token = UUID().uuidString
        let smallPath = "/stub/model-\(token)/vad.bin"
        let largePath = "/stub/model-\(token)/speech.bin"
        paths = [smallPath, largePath]
        catalog = SpeechModelCatalog(
            displayName: "Test model",
            recognition: .init(name: "speech.bin", bytes: Int64(large.count), sha256: sha256Hex(large), url: URL(string: "https://github.com\(largePath)")!),
            voiceActivity: .init(name: "vad.bin", bytes: Int64(small.count), sha256: sha256Hex(small), url: URL(string: "https://github.com\(smallPath)")!))
    }

    /// Serves both files and records the paths asked for, in order.
    func serve(requests: RequestLog) {
        for (path, data) in [(paths[0], small), (paths[1], large)] {
            StubURLProtocol.register(path: path) { stub in
                requests.record(path)
                if let range = stub.request.value(forHTTPHeaderField: "Range"), let start = Int(range.dropFirst("bytes=".count).dropLast()) {
                    stub.respond(status: 206, headers: ["Content-Range": "bytes \(start)-\(data.count - 1)/\(data.count)"], data: data.suffix(from: start))
                } else {
                    stub.respond(status: 200, data: data)
                }
            }
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct SpeechModelStoreTests {
    private let model = TestModel()

    private func store(in directory: URL, freeSpace: @escaping @Sendable (URL) -> Int64? = { _ in Int64.max }) -> SpeechModelStore {
        SpeechModelStore(
            catalog: model.catalog, directory: directory, client: AllowListedHTTPClient(protocolClasses: [StubURLProtocol.self]),
            freeSpace: freeSpace)
    }

    @Test func theCatalogMatchesTheReleaseAssets() {
        let catalog = SpeechModelCatalog.standard
        #expect(catalog.displayName == "Whisper large-v3 turbo")
        #expect(catalog.recognition.name == "ggml-large-v3-turbo-q8_0.bin")
        #expect(catalog.recognition.bytes == 874_188_075)
        #expect(catalog.recognition.sha256 == "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1")
        #expect(catalog.recognition.url.absoluteString == "https://github.com/mattivilola/lean-memo-models/releases/download/models-1/ggml-large-v3-turbo-q8_0.bin")
        #expect(catalog.voiceActivity.name == "ggml-silero-v5.1.2.bin")
        #expect(catalog.voiceActivity.bytes == 885_098)
        #expect(catalog.voiceActivity.sha256 == "29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf")
        #expect(catalog.voiceActivity.url.absoluteString == "https://github.com/mattivilola/lean-memo-models/releases/download/models-1/ggml-silero-v5.1.2.bin")
        #expect(catalog.files.map(\.name) == ["ggml-silero-v5.1.2.bin", "ggml-large-v3-turbo-q8_0.bin"])
        #expect(catalog.files.allSatisfy { NetworkDestination.allows($0.url) })
    }

    @Test func theInstallDirectoryIsOutsideTheRecordingsFolderAndCanBeOverridden() {
        let standard = SpeechModelCatalog.installDirectory()
        #expect(standard.path.hasSuffix("/com.mattivilola.leanmemo/Models"))
        #expect(!standard.path.hasPrefix(StorageLocation.defaultRoot.path))
        #expect(SpeechModelCatalog.installDirectory(override: "/tmp/models").path == "/tmp/models")
    }

    @Test func stateFollowsWhatIsOnDisk() throws {
        try withTemporaryDirectory { directory in
            let store = store(in: directory)
            #expect(store.state == .notInstalled)
            #expect(store.urls == nil)

            try model.small.prefix(1_000).write(to: directory.appending(path: "vad.bin.part"))
            #expect(store.state == .partial(bytes: 1_000))

            try model.small.write(to: directory.appending(path: "vad.bin"))
            #expect(store.state == .partial(bytes: 5_000))

            try model.large.prefix(2_000).write(to: directory.appending(path: "speech.bin.part"))
            #expect(store.state == .partial(bytes: 7_000))
            #expect(store.urls == nil)

            try model.large.write(to: directory.appending(path: "speech.bin"))
            #expect(store.state == .installed)
            #expect(store.urls == SpeechModelURLs(recognition: directory.appending(path: "speech.bin"), voiceActivity: directory.appending(path: "vad.bin")))
        }
    }

    @Test func aFileOfTheWrongSizeDoesNotCount() throws {
        try withTemporaryDirectory { directory in
            let store = store(in: directory)
            try model.small.write(to: directory.appending(path: "vad.bin"))
            try model.large.dropLast().write(to: directory.appending(path: "speech.bin"))
            #expect(store.state == .partial(bytes: 5_000))
            #expect(store.urls == nil)
        }
    }

    @Test func installsBothFilesSmallFirstAndReportsTheirTotal() async throws {
        let requests = RequestLog()
        model.serve(requests: requests)
        try await withTemporaryDirectory { directory in
            let store = store(in: directory)
            let seen = Mutex<[Int64]>([])
            try await store.install { bytes in seen.withLock { $0.append(bytes) } }
            #expect(store.state == .installed)
            #expect(try Data(contentsOf: directory.appending(path: "vad.bin")) == model.small)
            #expect(try Data(contentsOf: directory.appending(path: "speech.bin")) == model.large)
            let progress = seen.withLock { $0 }
            #expect(progress.last == store.catalog.totalBytes)
            #expect(progress == progress.sorted())
        }
        #expect(requests.all == model.paths)
    }

    @Test func installDownloadsOnlyWhatIsMissing() async throws {
        let requests = RequestLog()
        model.serve(requests: requests)
        try await withTemporaryDirectory { directory in
            let store = store(in: directory)
            try model.small.write(to: directory.appending(path: "vad.bin"))
            try model.large.prefix(400_000).write(to: directory.appending(path: "speech.bin.part"))
            try await store.install { _ in }
            #expect(store.state == .installed)
        }
        #expect(requests.all == [model.paths[1]])
    }

    @Test func refusesToStartWithoutRoomForTheRestAndTheReserve() async throws {
        let requests = RequestLog()
        model.serve(requests: requests)
        try await withTemporaryDirectory { directory in
            let missing = model.catalog.totalBytes - 5_000
            try model.small.write(to: directory.appending(path: "vad.bin"))
            let needed = missing + 200 * 1_024 * 1_024
            let tight = store(in: directory) { _ in needed - 1 }
            await #expect(throws: SpeechModelError.notEnoughSpace(neededBytes: needed)) { try await tight.install { _ in } }
            #expect(tight.state == .partial(bytes: 5_000))

            let enough = store(in: directory) { _ in needed }
            try await enough.install { _ in }
            #expect(enough.state == .installed)
        }
        #expect(requests.all == [model.paths[1]])
    }

    @Test func aChecksumMismatchLeavesNothingToResume() async throws {
        let token = UUID().uuidString
        let path = "/stub/bad-model-\(token)"
        StubURLProtocol.register(path: path) { $0.respond(status: 200, data: testPayload(5_000, seed: 99)) }
        let bad = SpeechModelCatalog(
            displayName: "Bad",
            recognition: model.catalog.recognition,
            voiceActivity: .init(name: "vad.bin", bytes: 5_000, sha256: sha256Hex(model.small), url: URL(string: "https://github.com\(path)")!))
        try await withTemporaryDirectory { directory in
            let store = SpeechModelStore(
                catalog: bad, directory: directory, client: AllowListedHTTPClient(protocolClasses: [StubURLProtocol.self]), freeSpace: { _ in .max })
            await #expect(throws: DownloadError.checksumMismatch) { try await store.install { _ in } }
            #expect(store.state == .notInstalled)
        }
    }

    @Test func deleteRemovesBothFilesAndPartialDownloads() throws {
        try withTemporaryDirectory { directory in
            let store = store(in: directory)
            try model.small.write(to: directory.appending(path: "vad.bin"))
            try model.large.write(to: directory.appending(path: "speech.bin"))
            try model.large.prefix(10).write(to: directory.appending(path: "speech.bin.part"))
            try Data("other".utf8).write(to: directory.appending(path: "other.txt"))
            try store.delete()
            #expect(store.state == .notInstalled)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["other.txt"])
        }
    }
}
