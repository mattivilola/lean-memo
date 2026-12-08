// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import LeanMemoCore

func testPayload(_ count: Int, seed: Int = 7) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ seed) })
}

func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func waitUntil(isolation: isolated (any Actor)? = #isolation, timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

@Suite(.timeLimit(.minutes(1))) struct DownloadTests {
    private let client = AllowListedHTTPClient(protocolClasses: [StubURLProtocol.self])
    private let size = 700 * 1_024 + 123

    private func path() -> String { "/stub/download-\(UUID().uuidString)" }

    private func url(_ path: String, host: String = "github.com") throws -> URL {
        try #require(URL(string: "https://\(host)\(path)"))
    }

    private func size(of url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? -1
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func partial(_ destination: URL) -> URL {
        destination.deletingLastPathComponent().appending(path: destination.lastPathComponent + ".part")
    }

    @Test func freshDownloadWritesTheFileAndReportsGrowingProgress() async throws {
        let data = testPayload(size)
        let path = path()
        let requested = Mutex<String?>(nil)
        StubURLProtocol.register(path: path) { stub in
            requested.withLock { $0 = stub.request.value(forHTTPHeaderField: "Range") }
            stub.respond(status: 200, data: data)
        }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            let seen = Mutex<[Int64]>([])
            try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { bytes in
                seen.withLock { $0.append(bytes) }
            }
            #expect(try Data(contentsOf: destination) == data)
            #expect(!exists(partial(destination)))
            let progress = seen.withLock { $0 }
            #expect(progress.first == 0)
            #expect(progress.last == Int64(data.count))
            #expect(progress == progress.sorted())
        }
        #expect(requested.withLock { $0 } == nil)
    }

    @Test func resumesAPartialFileWithARangeRequest() async throws {
        let data = testPayload(size)
        let path = path()
        let requested = Mutex<String?>(nil)
        let offset = 300 * 1_024
        StubURLProtocol.register(path: path) { stub in
            requested.withLock { $0 = stub.request.value(forHTTPHeaderField: "Range") }
            stub.respond(
                status: 206, headers: ["Content-Range": "bytes \(offset)-\(data.count - 1)/\(data.count)"], data: data.suffix(from: offset))
        }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try data.prefix(offset).write(to: partial(destination))
            let seen = Mutex<[Int64]>([])
            try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { bytes in
                seen.withLock { $0.append(bytes) }
            }
            #expect(try Data(contentsOf: destination) == data)
            #expect(!exists(partial(destination)))
            #expect(seen.withLock { $0.first } == Int64(offset))
        }
        #expect(requested.withLock { $0 } == "bytes=\(offset)-")
    }

    @Test func startsAgainWhenTheServerIgnoresTheRange() async throws {
        let data = testPayload(size)
        let path = path()
        let requested = Mutex<String?>(nil)
        StubURLProtocol.register(path: path) { stub in
            requested.withLock { $0 = stub.request.value(forHTTPHeaderField: "Range") }
            stub.respond(status: 200, data: data)
        }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try Data(repeating: 0xEE, count: 200 * 1_024).write(to: partial(destination))
            try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            #expect(try Data(contentsOf: destination) == data)
        }
        #expect(requested.withLock { $0 } == "bytes=\(200 * 1_024)-")
    }

    @Test func discardsAPartialFileLargerThanTheFile() async throws {
        let data = testPayload(size)
        let path = path()
        let requested = Mutex<String?>("untouched")
        StubURLProtocol.register(path: path) { stub in
            requested.withLock { $0 = stub.request.value(forHTTPHeaderField: "Range") }
            stub.respond(status: 200, data: data)
        }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try Data(repeating: 0xEE, count: data.count + 10).write(to: partial(destination))
            try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            #expect(try Data(contentsOf: destination) == data)
        }
        #expect(requested.withLock { $0 } == nil)
    }

    @Test func aCompletePartialFileIsVerifiedWithoutAConnection() async throws {
        let data = testPayload(size)
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try data.write(to: partial(destination))
            try await client.download(url("/stub/never-requested-\(UUID().uuidString)"), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            #expect(try Data(contentsOf: destination) == data)
        }
    }

    @Test func aChecksumMismatchDeletesThePartialFileAndKeepsTheOldFile() async throws {
        let data = testPayload(size)
        let path = path()
        StubURLProtocol.register(path: path) { $0.respond(status: 200, data: testPayload(data.count, seed: 99)) }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try Data("old".utf8).write(to: destination)
            await #expect(throws: DownloadError.checksumMismatch) {
                try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            }
            #expect(!exists(partial(destination)))
            #expect(try Data(contentsOf: destination) == Data("old".utf8))
        }
    }

    @Test func aShortFileFailsWithTheWrongSize() async throws {
        let data = testPayload(size)
        let path = path()
        StubURLProtocol.register(path: path) { $0.respond(status: 200, data: data.prefix(1_000)) }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            await #expect(throws: DownloadError.wrongSize(expected: Int64(data.count), actual: 1_000)) {
                try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            }
            #expect(!exists(partial(destination)))
            #expect(!exists(destination))
        }
    }

    @Test func aFileLongerThanAnnouncedIsStopped() async throws {
        let data = testPayload(size)
        let path = path()
        StubURLProtocol.register(path: path) { $0.respond(status: 200, data: data + testPayload(300 * 1_024)) }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            await #expect(throws: DownloadError.self) {
                try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            }
            #expect(!exists(destination))
        }
    }

    @Test func followsARedirectToAnAllowedHost() async throws {
        let data = testPayload(size)
        let path = path()
        let target = "/stub/target-\(UUID().uuidString)"
        let requested = Mutex<String?>(nil)
        StubURLProtocol.register(path: path) { $0.redirect(to: "https://release-assets.githubusercontent.com\(target)") }
        StubURLProtocol.register(path: target) { stub in
            requested.withLock { $0 = stub.request.value(forHTTPHeaderField: "Range") }
            stub.respond(status: 206, headers: ["Content-Range": "bytes 1024-\(data.count - 1)/\(data.count)"], data: data.suffix(from: 1_024))
        }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try data.prefix(1_024).write(to: partial(destination))
            try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            #expect(try Data(contentsOf: destination) == data)
        }
        #expect(requested.withLock { $0 } == "bytes=1024-")
    }

    @Test func refusesARedirectToAForbiddenHost() async throws {
        let path = path()
        let landing = "/stub/landing-\(UUID().uuidString)"
        StubURLProtocol.register(path: path) { $0.redirect(to: "https://forbidden-download.example\(landing)") }
        StubURLProtocol.register(path: landing) { $0.respond(status: 200, data: testPayload(10)) }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            await #expect(throws: DownloadError.unexpectedStatus(302)) {
                try await client.download(url(path), to: destination, expectedBytes: 10, sha256: sha256Hex(testPayload(10))) { _ in }
            }
            #expect(!exists(destination))
        }
        #expect(!StubURLProtocol.requested(host: "forbidden-download.example"))
    }

    @Test func refusesAHostThatIsNotListed() async throws {
        try await withTemporaryDirectory { directory in
            await #expect(throws: HTTPClientError.invalidRequest) {
                try await client.download(url("/x", host: "other-host.example"), to: directory.appending(path: "m.bin"), expectedBytes: 1, sha256: "") { _ in }
            }
            #expect(!StubURLProtocol.requested(host: "other-host.example"))
        }
    }

    @Test func reportsAnUnexpectedStatus() async throws {
        let path = path()
        StubURLProtocol.register(path: path) { $0.respond(status: 404, body: "missing") }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "m.bin")
            await #expect(throws: DownloadError.unexpectedStatus(404)) {
                try await client.download(url(path), to: destination, expectedBytes: 10, sha256: "") { _ in }
            }
            #expect(!exists(destination))
        }
    }

    @Test func refusesARangeThatDoesNotContinueThePartialFile() async throws {
        let data = testPayload(size)
        let path = path()
        StubURLProtocol.register(path: path) {
            $0.respond(status: 206, headers: ["Content-Range": "bytes 0-\(data.count - 1)/\(data.count)"], data: data)
        }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try data.prefix(1_024).write(to: partial(destination))
            await #expect(throws: DownloadError.invalidRange) {
                try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            }
            #expect(size(of: partial(destination)) == 1_024)
        }
    }

    @Test func aFailedConnectionKeepsThePartialFile() async throws {
        let data = testPayload(size)
        let path = path()
        StubURLProtocol.register(path: path) { $0.fail(with: .notConnectedToInternet) }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            try data.prefix(1_024).write(to: partial(destination))
            await #expect(throws: URLError.self) {
                try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            }
            #expect(size(of: partial(destination)) == 1_024)
        }
    }

    @Test func cancellationKeepsThePartialFileForResuming() async throws {
        let data = testPayload(size)
        let path = path()
        let received = 600 * 1_024
        StubURLProtocol.register(path: path) { stub in
            if let range = stub.request.value(forHTTPHeaderField: "Range"), let start = Int(range.dropFirst("bytes=".count).dropLast()) {
                stub.respond(
                    status: 206, headers: ["Content-Range": "bytes \(start)-\(data.count - 1)/\(data.count)"], data: data.suffix(from: start))
            } else {
                stub.respondAndStall(status: 200, data: data.prefix(received))
            }
        }
        try await withTemporaryDirectory { directory in
            let destination = directory.appending(path: "model.bin")
            let download = Task {
                try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            }
            #expect(await waitUntil { size(of: partial(destination)) >= received })
            download.cancel()
            await #expect(throws: CancellationError.self) { try await download.value }
            #expect(size(of: partial(destination)) == received)
            #expect(!exists(destination))

            try await client.download(url(path), to: destination, expectedBytes: Int64(data.count), sha256: sha256Hex(data)) { _ in }
            #expect(try Data(contentsOf: destination) == data)
        }
    }
}
