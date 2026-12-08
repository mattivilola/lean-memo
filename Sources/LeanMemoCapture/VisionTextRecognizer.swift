// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import LeanMemoCore
import Vision

/// Reads the text in a picture with Vision, on the Mac.
public struct VisionTextRecognizer: TextRecognizing {
    private let preferredLanguages: [String]

    public init(preferredLanguages: [String] = Locale.preferredLanguages) {
        self.preferredLanguages = preferredLanguages
    }

    public func recognizeText(in image: CGImage) async throws -> String {
        try await Self.recognize(image, preferredLanguages: preferredLanguages)
    }

    @concurrent private static func recognize(_ image: CGImage, preferredLanguages: [String]) async throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = RecognitionLanguages.select(
            preferred: preferredLanguages, supported: try request.supportedRecognitionLanguages())
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

enum RecognitionLanguages {
    /// The supported languages that match the preferred ones, in that order, and always English.
    static func select(preferred: [String], supported: [String]) -> [String] {
        var selected: [String] = []
        for language in preferred {
            if let match = supported.first(where: { matches(language, $0) }), !selected.contains(match) { selected.append(match) }
        }
        if !selected.contains(where: { code(of: $0) == "en" }), let english = supported.first(where: { code(of: $0) == "en" }) {
            selected.append(english)
        }
        return selected
    }

    /// The same language, and the same script where both have one: Traditional and Simplified Chinese differ.
    private static func matches(_ preferred: String, _ supported: String) -> Bool {
        let (lhs, rhs) = (Locale.Language(identifier: preferred), Locale.Language(identifier: supported))
        return lhs.languageCode == rhs.languageCode && script(of: lhs) == script(of: rhs)
    }

    private static func script(of language: Locale.Language) -> Locale.Script? {
        Locale.Language(identifier: language.maximalIdentifier).script
    }

    private static func code(of language: String) -> String? {
        Locale.Language(identifier: language).languageCode?.identifier
    }
}
