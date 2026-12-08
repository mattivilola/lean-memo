// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization
import Testing
@testable import LeanMemoCore

@MainActor
@Suite(.timeLimit(.minutes(1))) struct SpeechModelInstallerTests {
    private let model = TestModel()

    private func makeInstaller(in directory: URL, freeSpace: @escaping @Sendable (URL) -> Int64? = { _ in .max }) -> SpeechModelInstaller {
        SpeechModelInstaller(store: SpeechModelStore(
            catalog: model.catalog, directory: directory, client: AllowListedHTTPClient(protocolClasses: [StubURLProtocol.self]),
            freeSpace: freeSpace))
    }

    private func isDownloading(_ installer: SpeechModelInstaller) -> Bool {
        if case .downloading = installer.status { true } else { false }
    }

    @Test func downloadingInstallsTheModelAndTellsTheApp() async throws {
        model.serve(requests: RequestLog())
        try await withTemporaryDirectory { directory in
            let installer = makeInstaller(in: directory)
            var installed = 0
            installer.onInstalled = { installed += 1 }
            #expect(installer.status == .notInstalled)
            installer.download()
            #expect(isDownloading(installer))
            #expect(await waitUntil { installer.status == .installed })
            #expect(installer.failure == nil)
            #expect(installed == 1)
        }
    }

    @Test func deletingTheModelStartsFromNothing() async throws {
        model.serve(requests: RequestLog())
        try await withTemporaryDirectory { directory in
            let installer = makeInstaller(in: directory)
            installer.download()
            #expect(await waitUntil { installer.status == .installed })
            installer.delete()
            #expect(installer.status == .notInstalled)
        }
    }

    @Test func aFailedConnectionShowsAsNoConnectionAndKeepsWhatWasDownloaded() async throws {
        StubURLProtocol.register(path: model.paths[0]) { $0.fail(with: .notConnectedToInternet) }
        try await withTemporaryDirectory { directory in
            let installer = makeInstaller(in: directory)
            installer.download()
            #expect(await waitUntil { installer.failure != nil })
            #expect(installer.failure == .noConnection)
            #expect(installer.status == .notInstalled)
        }
    }

    @Test func aDamagedDownloadShowsAsAChecksumFailure() async throws {
        StubURLProtocol.register(path: model.paths[0]) { $0.respond(status: 200, data: testPayload(5_000, seed: 99)) }
        try await withTemporaryDirectory { directory in
            let installer = makeInstaller(in: directory)
            installer.download()
            #expect(await waitUntil { installer.failure != nil })
            #expect(installer.failure == .checksum)
            #expect(installer.status == .notInstalled)
        }
    }

    @Test func notEnoughSpaceNamesWhatIsNeeded() async throws {
        try await withTemporaryDirectory { directory in
            let installer = makeInstaller(in: directory) { _ in 1_000 }
            installer.download()
            #expect(await waitUntil { installer.failure != nil })
            #expect(installer.failure == .notEnoughSpace(neededBytes: model.catalog.totalBytes + 200 * 1_024 * 1_024))
        }
    }

    @Test func cancellingKeepsThePartialDownloadAndResumingFinishesIt() async throws {
        let received = 600 * 1_024
        let data = model.large
        StubURLProtocol.register(path: model.paths[0]) { $0.respond(status: 200, data: model.small) }
        let stall = Mutex(true)
        StubURLProtocol.register(path: model.paths[1]) { stub in
            if let range = stub.request.value(forHTTPHeaderField: "Range"), let start = Int(range.dropFirst("bytes=".count).dropLast()) {
                stub.respond(status: 206, headers: ["Content-Range": "bytes \(start)-\(data.count - 1)/\(data.count)"], data: data.suffix(from: start))
            } else if stall.withLock({ $0 }) {
                stub.respondAndStall(status: 200, data: data.prefix(received))
            }
        }
        try await withTemporaryDirectory { directory in
            let installer = makeInstaller(in: directory)
            installer.download()
            #expect(await waitUntil { if case .downloading(let bytes) = installer.status { bytes > 5_000 + 400 * 1_024 } else { false } })
            installer.cancel()
            #expect(await waitUntil { if case .partial = installer.status { true } else { false } })
            #expect(installer.failure == nil)
            stall.withLock { $0 = false }
            installer.download()
            #expect(await waitUntil { installer.status == .installed })
        }
    }
}
