// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Synchronization

/// Receives one file download for `AllowListedHTTPClient`: appends each chunk to the partial file as it arrives,
/// so the file is never held in memory, and reports how many bytes the partial file holds.
final class DownloadTransfer: NSObject, URLSessionDataDelegate {
    /// The partial file is reported at most this often.
    private static let reportInterval: Int64 = 512 * 1_024

    private struct State {
        var handle: FileHandle?
        var written: Int64
        var reported: Int64
        var stopped = false
        var failure: (any Error)?
    }

    /// Bytes in the partial file, ending when the transfer completes. A failed transfer ends it with the error.
    let progress: AsyncThrowingStream<Int64, any Error>

    private let continuation: AsyncThrowingStream<Int64, any Error>.Continuation
    private let state: Mutex<State>
    private let partial: URL
    private let offset: Int64
    private let expectedBytes: Int64
    private let range: String?

    /// `offset` is the size of the partial file when the transfer starts, and `range` the `Range` header that asks to
    /// continue from there.
    init(partial: URL, offset: Int64, expectedBytes: Int64, range: String?) {
        self.partial = partial
        self.offset = offset
        self.expectedBytes = expectedBytes
        self.range = range
        state = Mutex(State(written: offset, reported: offset))
        (progress, continuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Ends all writing to the partial file, which stays as it is. Safe to call from any thread.
    func stop() {
        state.withLock { state in
            state.stopped = true
            try? state.handle?.close()
            state.handle = nil
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard NetworkDestination.allows(request.url) else { return nil }
        // The download servers sit behind a redirect, and the range must reach them.
        var redirected = request
        if let range { redirected.setValue(range, forHTTPHeaderField: "Range") }
        return redirected
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        do {
            guard let response = response as? HTTPURLResponse else { throw HTTPClientError.invalidResponse }
            try open(for: response)
            return .allow
        } catch {
            fail(error)
            return .cancel
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            let report: Int64? = try state.withLock { state in
                guard !state.stopped, let handle = state.handle else { return nil }
                try handle.write(contentsOf: data)
                state.written += Int64(data.count)
                guard state.written <= expectedBytes else {
                    throw DownloadError.wrongSize(expected: expectedBytes, actual: state.written)
                }
                guard state.written - state.reported >= Self.reportInterval else { return nil }
                state.reported = state.written
                return state.written
            }
            if let report { continuation.yield(report) }
        } catch {
            fail(error)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let outcome = state.withLock { state -> (written: Int64, error: (any Error)?) in
            try? state.handle?.close()
            state.handle = nil
            return (state.written, state.failure ?? error)
        }
        if let error = outcome.error {
            continuation.finish(throwing: error)
        } else {
            continuation.yield(outcome.written)
            continuation.finish()
        }
    }

    // MARK: Response

    /// Opens the partial file for what the server answered: appended to for a matching `206`, started again for `200`.
    private func open(for response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 206:
            guard offset > 0, let range = ContentRange(response.value(forHTTPHeaderField: "Content-Range")),
                  range.start == offset, range.total == nil || range.total == expectedBytes
            else { throw DownloadError.invalidRange }
            try openHandle(truncating: false)
        case 200:
            try openHandle(truncating: true)
        case 416:
            try? FileManager.default.removeItem(at: partial)
            throw DownloadError.unexpectedStatus(416)
        default:
            throw DownloadError.unexpectedStatus(response.statusCode)
        }
    }

    private func openHandle(truncating: Bool) throws {
        if !FileManager.default.fileExists(atPath: partial.path) {
            guard FileManager.default.createFile(atPath: partial.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        }
        let handle = try FileHandle(forWritingTo: partial)
        do {
            if truncating {
                try handle.truncate(atOffset: 0)
            } else {
                try handle.seekToEnd()
            }
        } catch {
            try? handle.close()
            throw error
        }
        state.withLock { state in
            if state.stopped {
                try? handle.close()
            } else {
                state.handle = handle
                state.written = truncating ? 0 : offset
                state.reported = state.written
            }
        }
    }

    private func fail(_ error: any Error) {
        state.withLock { state in
            if state.failure == nil { state.failure = error }
            try? state.handle?.close()
            state.handle = nil
        }
    }
}

/// The `Content-Range` of a `206` answer: `bytes <start>-<end>/<total>`, where the total may be unknown (`*`).
private struct ContentRange {
    let start: Int64
    let total: Int64?

    init?(_ header: String?) {
        guard let header, let match = header.wholeMatch(of: /bytes (\d+)-(\d+)\/(\d+|\*)/), let start = Int64(match.output.1) else { return nil }
        self.start = start
        total = Int64(match.output.3)
    }
}
