// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoUI

@Suite struct LocalizationTests {
    private static let languages = ["en", "fi", "es"]

    private func table(_ language: String) throws -> [String: String] {
        let path = try #require(UIResources.bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language))
        return try #require(NSDictionary(contentsOfFile: path) as? [String: String])
    }

    @Test(arguments: languages) func keysMatchEnglishAndValuesAreNotEmpty(language: String) throws {
        let english = try table("en")
        let other = try table(language)
        #expect(Set(other.keys) == Set(english.keys))
        #expect(!other.isEmpty)
        for (key, value) in other {
            #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language): \(key)")
        }
    }

    @Test(arguments: languages) func placeholdersMatchEnglish(language: String) throws {
        let english = try table("en")
        let other = try table(language)
        for (key, value) in english {
            #expect(Self.placeholders(in: other[key] ?? "") == Self.placeholders(in: value), "\(language): \(key)")
        }
    }

    @Test func stringsResolveForTheRequestedLocale() {
        #expect(L10n.string("action.stop", locale: Locale(identifier: "en")) == "Stop")
        #expect(L10n.string("action.stop", locale: Locale(identifier: "fi")) == "Lopeta")
        #expect(L10n.string("action.stop", locale: Locale(identifier: "es_ES")) == "Detener")
        #expect(L10n.string("status.detected", "Zoom", locale: Locale(identifier: "es")) == "Llamada de Zoom detectada")
        #expect(L10n.string("banner.countdown", 3, locale: Locale(identifier: "fi")) == "Tallennus alkaa 3 s kuluttua")
    }

    @Test(arguments: languages) func pluralStringsResolveForEveryCount(language: String) {
        let locale = Locale(identifier: language)
        for key in ["storage.cleanup.count", "storage.cleanup.title", "storage.cleanup.failed", "transcription.status.noModel", "library.matches", "library.attendees.others"] {
            for count in [0, 1, 2, 5, 21] {
                let text = L10n.plural(key, count: count, locale: locale)
                #expect(text.contains(String(count)), "\(language): \(key) \(count): \(text)")
                #expect(!text.contains("%") && !text.contains(key), "\(language): \(key) \(count): \(text)")
            }
        }
    }

    @Test func pluralFormsFollowEachLanguagesRules() {
        func count(_ number: Int, _ language: String) -> String {
            L10n.plural("storage.cleanup.count", count: number, locale: Locale(identifier: language))
        }
        #expect(count(1, "en") == "1 recording")
        #expect(count(2, "en") == "2 recordings")
        #expect(count(1, "fi") == "1 tallenne")
        #expect(count(5, "fi") == "5 tallennetta")
        #expect(count(1, "es") == "1 grabación")
        #expect(count(5, "es") == "5 grabaciones")
        #expect(count(1_000_000, "es").hasSuffix("de grabaciones"))
        #expect(L10n.plural("storage.cleanup.failed", count: 2, locale: Locale(identifier: "en")) == "2 recordings could not be cleaned up.")
    }

    @Test func unsupportedLocalesFallBackToEnglish() {
        #expect(L10n.string("action.stop", locale: Locale(identifier: "de")) == "Stop")
    }

    @Test func everyKeyUsedInSourcesExists() throws {
        let english = try table("en")
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources", directoryHint: .isDirectory)
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var checked = 0
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: /\b(?:t|self|L10n\.string)\("([A-Za-z]+(?:\.[A-Za-z]+)+)"/) {
                let key = String(match.output.1)
                #expect(english[key] != nil, "\(file.lastPathComponent): missing key \(key)")
                checked += 1
            }
        }
        #expect(checked > 40)
    }

    /// A key written twice keeps only one of its texts, and nothing says which.
    @Test(arguments: languages) func everyKeyIsDefinedOnce(language: String) throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/LeanMemoUI/Resources/\(language).lproj/Localizable.strings")
        let keys = try String(contentsOf: file, encoding: .utf8).matches(of: #/(?m)^"([^"]+)" = /#).map { String($0.output.1) }
        let repeated = Dictionary(grouping: keys, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        #expect(repeated.isEmpty, "\(language): \(repeated)")
        #expect(keys.count > 40)
    }

    @Test func everyNetworkUseHasItsStrings() throws {
        for language in Self.languages {
            let strings = try table(language)
            for use in NetworkDestination.allCases.flatMap({ $0.uses(in: .official) }) {
                for key in [use.purposeKey, use.triggerKey, use.sentKey] {
                    #expect(strings[key] != nil, "\(language): missing key \(key)")
                }
            }
        }
    }

    /// The texts for a failed call to the AI are real sentences in every language, with their arguments filled in.
    @Test(arguments: languages) func aiErrorTextsResolve(language: String) {
        let locale = Locale(identifier: language)
        let plain = [
            "invalidAddress", "unauthorized", "notFound", "rateLimited", "offline", "timedOut", "declined", "cutOff", "badAnswer", "tooLong",
            "keyNotSaved", "notSignedIn.codex", "notSignedIn.antigravity",
        ]
        for name in plain {
            let key = "ai.error.\(name)"
            let text = L10n.string(key, locale: locale)
            #expect(text != key && !text.contains("%"), "\(language): \(key)")
        }
        #expect(L10n.string("ai.error.modelNotListed", "gpt-6-sol", locale: locale).contains("gpt-6-sol"))
        #expect(L10n.string("ai.error.toolNotFound", "Codex", locale: locale).contains("Codex"))
        #expect(L10n.string("ai.error.status", 502, locale: locale).contains("502"))
        let withMessage = L10n.string("ai.error.statusMessage", 400, "context too long", locale: locale)
        #expect(withMessage.contains("400") && withMessage.contains("context too long"))
    }

    /// The texts of a subscription are real sentences in every language, with the tool, its vendor and the account filled in.
    @Test(arguments: languages) func subscriptionTextsResolve(language: String) {
        let locale = Locale(identifier: language)
        for kind in AIProviderKind.allCases.filter(\.isSubscription) {
            let arguments = [kind.toolName, kind.vendor, kind.account]
            let texts = [
                L10n.string("ai.tool.footer", kind.toolName, kind.vendor, locale: locale),
                L10n.string("ai.tool.consent.title", kind.toolName, kind.vendor, locale: locale),
                L10n.string("ai.tool.consent.message", kind.toolName, kind.vendor, kind.account, locale: locale),
                L10n.string("network.tool.sent.how", kind.toolName, kind.vendor, kind.account, locale: locale),
            ]
            for text in texts {
                #expect(!text.contains("%") && !text.hasPrefix("ai.") && !text.hasPrefix("network."), "\(language): \(text)")
                #expect(text.contains(kind.toolName) || text.contains(kind.vendor), "\(language): \(text)")
            }
            #expect(texts[2].contains(kind.account) && texts[3].contains(kind.account), "\(language): \(arguments)")
        }
    }

    /// The Screenshots tab builds the keys of the origins from their names, and the kinds' keys are in a switch, so the source check above
    /// cannot see them.
    @Test(arguments: languages) func everyScreenshotKindAndOriginHasItsString(language: String) throws {
        let strings = try table(language)
        for kind in ScreenshotKind.allCases { #expect(strings[kind.localizationKey] != nil, "\(language): \(kind)") }
        for origin in [Screenshot.Origin.manual, .start, .timed, .change] {
            #expect(strings["screenshots.origin.\(origin.rawValue)"] != nil, "\(language): \(origin)")
        }
    }

    private static func placeholders(in string: String) -> [String] {
        string.matches(of: /%[0-9$]*[@d]/).map { String($0.output) }.sorted()
    }
}
