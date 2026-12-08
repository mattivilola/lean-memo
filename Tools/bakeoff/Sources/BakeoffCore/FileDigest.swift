// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation

public enum FileDigest {
    /// SHA-256 of one file, streamed so large models are not loaded into memory.
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    /// Digest of a model that is a file or a directory. A directory is hashed as
    /// the SHA-256 of the sorted `relative/path:file-sha256` lines of its files.
    public static func digest(of url: URL) throws -> String {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw CocoaError(.fileNoSuchFile)
        }
        if !isDirectory.boolValue { return try sha256(of: url) }
        var lines: [String] = []
        for relative in try regularFiles(in: url) {
            lines.append("\(relative):\(try sha256(of: url.appendingPathComponent(relative)))")
        }
        return hex(SHA256.hash(data: Data(lines.sorted().joined(separator: "\n").utf8)))
    }

    /// Total size in bytes of a file or of all files in a directory.
    public static func size(of url: URL) -> Int64 {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            return ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int64) ?? 0
        }
        return ((try? regularFiles(in: url)) ?? []).reduce(0) { $0 + size(of: url.appendingPathComponent($1)) }
    }

    private static func regularFiles(in directory: URL) throws -> [String] {
        guard
            let enumerator = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        let base = directory.resolvingSymlinksInPath().path
        var files: [String] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            files.append(String(url.resolvingSymlinksInPath().path.dropFirst(base.count + 1)))
        }
        return files
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
