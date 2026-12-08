// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing
@testable import LeanMemoCapture

@Suite struct RecognitionLanguagesTests {
    private let supported = ["en-US", "fr-FR", "es-ES", "fi-FI", "zh-Hans", "zh-Hant", "pt-BR"]

    @Test func preferredLanguagesComeFirstAndEnglishIsAlwaysThere() {
        #expect(RecognitionLanguages.select(preferred: ["fi-FI", "es-ES"], supported: supported) == ["fi-FI", "es-ES", "en-US"])
        #expect(RecognitionLanguages.select(preferred: ["en-GB", "fr-CA"], supported: supported) == ["en-US", "fr-FR"])
    }

    @Test func languagesVisionDoesNotSupportAreDropped() {
        #expect(RecognitionLanguages.select(preferred: ["sv-SE", "es-MX"], supported: supported) == ["es-ES", "en-US"])
        #expect(RecognitionLanguages.select(preferred: ["sv-SE"], supported: supported) == ["en-US"])
    }

    @Test func chineseKeepsItsScript() {
        #expect(RecognitionLanguages.select(preferred: ["zh-Hant-TW"], supported: supported) == ["zh-Hant", "en-US"])
        #expect(RecognitionLanguages.select(preferred: ["zh-CN"], supported: supported) == ["zh-Hans", "en-US"])
    }

    @Test func aLanguageIsListedOnce() {
        #expect(RecognitionLanguages.select(preferred: ["fi-FI", "fi"], supported: supported) == ["fi-FI", "en-US"])
    }

    @Test func withoutEnglishSupportNothingIsAdded() {
        #expect(RecognitionLanguages.select(preferred: ["fi-FI"], supported: ["fi-FI"]) == ["fi-FI"])
    }
}
