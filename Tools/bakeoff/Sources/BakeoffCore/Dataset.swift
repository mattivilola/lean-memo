// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// One recording with its reference transcript and optional extras.
public struct DatasetItem: Equatable, Sendable {
    public var name: String
    public var audioURL: URL
    public var reference: String
    public var terms: [String]
    public var language: LanguageHint?
}

public enum DatasetError: Error, CustomStringConvertible {
    case notADirectory(URL)
    case empty(URL)
    case invalidLanguage(String, file: String)

    public var description: String {
        switch self {
        case .notADirectory(let url): return "dataset directory not found: \(url.path)"
        case .empty(let url): return "no NAME.(m4a|wav|caf) + NAME.ref.txt pairs in \(url.path)"
        case .invalidLanguage(let value, let file): return "\(file): language must be fi, en or auto, not '\(value)'"
        }
    }
}

public struct Dataset: Sendable {
    public static let audioExtensions = ["m4a", "wav", "caf"]

    public var items: [DatasetItem]
    /// Audio files that were skipped because `NAME.ref.txt` is missing.
    public var skipped: [String]

    public static func load(from directory: URL) throws -> Dataset {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw DatasetError.notADirectory(directory) }
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var items: [DatasetItem] = []
        var skipped: [String] = []
        for audio in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where audioExtensions.contains(audio.pathExtension.lowercased()) {
            let name = audio.deletingPathExtension().lastPathComponent
            let referenceURL = directory.appendingPathComponent("\(name).ref.txt")
            guard let reference = try? String(contentsOf: referenceURL, encoding: .utf8) else {
                skipped.append(audio.lastPathComponent)
                continue
            }
            let terms = ((try? String(contentsOf: directory.appendingPathComponent("\(name).terms.txt"), encoding: .utf8)) ?? "")
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var language: LanguageHint?
            let languageFile = "\(name).lang"
            if let raw = try? String(contentsOf: directory.appendingPathComponent(languageFile), encoding: .utf8) {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsed = LanguageHint(rawValue: value) else {
                    throw DatasetError.invalidLanguage(value, file: languageFile)
                }
                language = parsed
            }
            items.append(DatasetItem(name: name, audioURL: audio, reference: reference, terms: terms, language: language))
        }
        guard !items.isEmpty else { throw DatasetError.empty(directory) }
        return Dataset(items: items, skipped: skipped)
    }
}
