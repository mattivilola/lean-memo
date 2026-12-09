// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct AppSettingsTests {
    private func withSettings(_ body: (AppSettings, UserDefaults) throws -> Void) throws {
        let name = "LeanMemoTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(AppSettings(defaults: defaults), defaults)
    }

    @Test func defaultValues() throws {
        try withSettings { settings, _ in
            #expect(settings.isEnabled)
            #expect(settings.autoRecordMeetings)
            #expect(settings.storageRootPath == nil)
            #expect(settings.audioRetention == .days90)
            #expect(settings.recordingPill == .automatic)
            #expect(settings.consentLineLanguage == .english)
            #expect(settings.customConsentLine == nil)
            #expect(settings.hotkeys == Hotkey.defaults)
            #expect(settings.disabledMeetingAppIDs.isEmpty)
            #expect(settings.transcriptionLanguage == .auto)
            #expect(settings.transcriptionVocabulary.isEmpty)
            #expect(settings.modelsPath == nil)
            #expect(!settings.welcomeGuideSeen)
            #expect(settings.welcomeGuideStep == nil)
            #expect(settings.aiAddress == "https://api.openai.com/v1")
            #expect(settings.aiModel == "gpt-6-luna")
            #expect(!settings.aiConnected)
            #expect(settings.aiNotesAutomatic)
            #expect(settings.aiProvider == .server)
            for kind in AIProviderKind.allCases {
                #expect(settings.subscriptionModel(for: kind).isEmpty)
                #expect(settings.toolPath(for: kind) == nil)
            }
            #expect(!settings.screenshotAtStart)
            #expect(settings.screenshotInterval == .off)
            #expect(!settings.screenshotOnChange)
            #expect(!settings.automaticScreenshotsAreOn)
            #expect(!settings.saveLocation)
            #expect(!settings.useCalendar)
        }
    }

    @Test func theAIConnectionIsRemembered() throws {
        try withSettings { settings, defaults in
            settings.aiAddress = "http://localhost:11434/v1"
            settings.aiModel = "llama3"
            settings.aiConnected = true
            settings.aiNotesAutomatic = false
            let reread = AppSettings(defaults: defaults)
            #expect(reread.aiAddress == "http://localhost:11434/v1")
            #expect(reread.aiModel == "llama3")
            #expect(reread.aiConnected)
            #expect(!reread.aiNotesAutomatic)
        }
    }

    @Test func theKindOfAIAndEachSubscriptionsModelAndToolAreRememberedSeparately() throws {
        try withSettings { settings, defaults in
            settings.aiProvider = .antigravity
            settings.setSubscriptionModel("gpt-6-terra", for: .codex)
            settings.setSubscriptionModel("gemini-3", for: .antigravity)
            settings.setToolPath("/Applications/Tools/codex", for: .codex)
            settings.setToolPath("/Applications/Tools/agy", for: .antigravity)
            settings.aiModel = "llama3"
            let reread = AppSettings(defaults: defaults)
            #expect(reread.aiProvider == .antigravity)
            #expect(reread.subscriptionModel(for: .codex) == "gpt-6-terra")
            #expect(reread.subscriptionModel(for: .antigravity) == "gemini-3")
            #expect(reread.toolPath(for: .codex) == "/Applications/Tools/codex")
            #expect(reread.toolPath(for: .antigravity) == "/Applications/Tools/agy")
            #expect(reread.aiModel == "llama3")
            reread.setToolPath(nil, for: .codex)
            #expect(AppSettings(defaults: defaults).toolPath(for: .codex) == nil)
            #expect(AppSettings(defaults: defaults).toolPath(for: .antigravity) == "/Applications/Tools/agy")
        }
    }

    @Test func theServerKindHasNeitherASubscriptionModelNorAToolPath() throws {
        try withSettings { settings, _ in
            settings.setSubscriptionModel("ignored", for: .server)
            settings.setToolPath("/ignored", for: .server)
            #expect(settings.subscriptionModel(for: .server).isEmpty)
            #expect(settings.toolPath(for: .server) == nil)
            #expect(settings.aiModel == "gpt-6-luna")
        }
    }

    @Test func anUnknownKindOfAIFallsBackToTheServer() throws {
        try withSettings { settings, defaults in
            defaults.set("something-new", forKey: "aiProvider")
            #expect(settings.aiProvider == .server)
        }
    }

    @Test func contextSettingsAreStored() throws {
        try withSettings { settings, defaults in
            settings.saveLocation = true
            settings.useCalendar = true
            settings.screenshotAtStart = true
            settings.screenshotInterval = .minutes5
            settings.screenshotOnChange = true
            #expect(settings.saveLocation && settings.useCalendar && settings.screenshotAtStart && settings.screenshotOnChange)
            #expect(settings.screenshotInterval == .minutes5)
            #expect(defaults.string(forKey: "screenshotInterval") == "minutes5")
            #expect(AppSettings(defaults: defaults).screenshotInterval == .minutes5)
        }
    }

    @Test func automaticScreenshotsAreOnWhenAnyOptionIsOn() throws {
        try withSettings { settings, _ in
            settings.screenshotAtStart = true
            #expect(settings.automaticScreenshotsAreOn)
            settings.screenshotAtStart = false
            settings.screenshotInterval = .minutes10
            #expect(settings.automaticScreenshotsAreOn)
            settings.screenshotInterval = .off
            settings.screenshotOnChange = true
            #expect(settings.automaticScreenshotsAreOn)
            settings.screenshotOnChange = false
            #expect(!settings.automaticScreenshotsAreOn)
        }
    }

    @Test func eachScreenshotIntervalHasItsDuration() {
        #expect(ScreenshotInterval.allCases.map(\.duration) == [nil, 120, 300, 600])
    }

    @Test func welcomeGuideStepIsRememberedAndCleared() throws {
        try withSettings { settings, defaults in
            settings.welcomeGuideStep = "permissions"
            #expect(settings.welcomeGuideStep == "permissions")
            #expect(defaults.string(forKey: "welcomeGuideStep") == "permissions")
            settings.welcomeGuideStep = nil
            #expect(settings.welcomeGuideStep == nil)
        }
    }

    @Test func welcomeGuideSeenIsRemembered() throws {
        try withSettings { settings, defaults in
            settings.welcomeGuideSeen = true
            #expect(settings.welcomeGuideSeen)
            #expect(defaults.bool(forKey: "welcomeGuideSeen"))
            settings.welcomeGuideSeen = false
            #expect(!settings.welcomeGuideSeen)
        }
    }

    @Test func roundTrips() throws {
        try withSettings { settings, _ in
            settings.isEnabled = false
            settings.autoRecordMeetings = false
            settings.storageRootPath = "/tmp/x"
            settings.audioRetention = .forever
            settings.recordingPill = .never
            settings.consentLineLanguage = .finnish
            settings.customConsentLine = "Hi"
            settings.disabledMeetingAppIDs = ["slack", "arc"]
            var hotkeys = Hotkey.defaults
            hotkeys[.pause] = Hotkey(keyCode: 1, modifiers: [.command])
            settings.hotkeys = hotkeys
            #expect(!settings.isEnabled)
            #expect(!settings.autoRecordMeetings)
            #expect(settings.storageRootPath == "/tmp/x")
            #expect(settings.audioRetention == .forever)
            #expect(settings.recordingPill == .never)
            #expect(settings.consentLineLanguage == .finnish)
            #expect(settings.customConsentLine == "Hi")
            #expect(settings.disabledMeetingAppIDs == ["slack", "arc"])
            #expect(settings.hotkeys == hotkeys)
            settings.storageRootPath = nil
            #expect(settings.storageRootPath == nil)
        }
    }

    @Test func transcriptionSettings() throws {
        try withSettings { settings, defaults in
            settings.transcriptionLanguage = .finnish
            #expect(settings.transcriptionLanguage == .finnish)
            #expect(defaults.string(forKey: "transcriptionLanguage") == "fi")
            defaults.set("klingon", forKey: "transcriptionLanguage")
            #expect(settings.transcriptionLanguage == .auto)

            settings.transcriptionVocabulary = "  Anna, Leanmemo \n"
            #expect(settings.transcriptionVocabulary == "Anna, Leanmemo")
            settings.transcriptionVocabulary = "   "
            #expect(settings.transcriptionVocabulary.isEmpty)

            defaults.set("/tmp/models", forKey: "modelsPath")
            #expect(settings.modelsPath == "/tmp/models")
        }
    }

    @Test func corruptHotkeyDataFallsBackToDefaults() throws {
        try withSettings { settings, defaults in
            defaults.set(Data("not json".utf8), forKey: "hotkeys")
            #expect(settings.hotkeys == Hotkey.defaults)
            defaults.set(Data(#"{"pause":{"keyCode":"x"}}"#.utf8), forKey: "hotkeys")
            #expect(settings.hotkeys == Hotkey.defaults)
        }
    }

    @Test func unknownHotkeyActionsAreIgnored() throws {
        try withSettings { settings, defaults in
            defaults.set(Data(#"{"fly":{"keyCode":1,"modifiers":1},"pause":{"keyCode":2,"modifiers":8}}"#.utf8), forKey: "hotkeys")
            var expected = Hotkey.defaults
            expected[.pause] = Hotkey(keyCode: 2, modifiers: [.command])
            #expect(settings.hotkeys == expected)
        }
    }

    @Test func invalidRawValuesFallBackToDefaults() throws {
        try withSettings { settings, defaults in
            defaults.set("bogus", forKey: "audioRetention")
            defaults.set("bogus", forKey: "recordingPill")
            defaults.set("bogus", forKey: "consentLineLanguage")
            #expect(settings.audioRetention == .days90)
            #expect(settings.recordingPill == .automatic)
            #expect(settings.consentLineLanguage == .english)
        }
    }

    @Test func consentLineRules() throws {
        try withSettings { settings, _ in
            #expect(settings.effectiveConsentLine == "Heads-up: I'm keeping a private local transcript of this call for my own notes.")
            settings.consentLineLanguage = .spanish
            #expect(settings.effectiveConsentLine == "Aviso: guardo una transcripción privada y local de esta llamada para mis propias notas.")
            settings.consentLineLanguage = .finnish
            #expect(settings.effectiveConsentLine == "Tiedoksi: tallennan tästä puhelusta yksityisen, paikallisen litteraatin omia muistiinpanojani varten.")
            settings.customConsentLine = "   \n "
            #expect(settings.effectiveConsentLine == ConsentLine.text(for: .finnish))
            settings.customConsentLine = "  Custom line \n"
            #expect(settings.effectiveConsentLine == "Custom line")
        }
    }
}
