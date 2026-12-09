// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum AudioRetention: String, CaseIterable, Sendable {
    case days7, days30, days90, days180, days365, forever

    public var days: Int? {
        switch self {
        case .days7: 7
        case .days30: 30
        case .days90: 90
        case .days180: 180
        case .days365: 365
        case .forever: nil
        }
    }
}

public enum RecordingPillMode: String, CaseIterable, Sendable {
    case automatic, always, never
}

/// The language of speech in recordings: detected for each stretch of audio, or fixed to one language.
/// The raw value is `auto` or an ISO 639-1 code, as the worker takes it.
public enum TranscriptionLanguage: String, CaseIterable, Sendable {
    case auto
    case english = "en"
    case finnish = "fi"
    case spanish = "es"
}

public struct AppSettings: Sendable {
    private enum Key {
        static let isEnabled = "isEnabled"
        static let autoRecordMeetings = "autoRecordMeetings"
        static let storageRootPath = "storageRootPath"
        static let audioRetention = "audioRetention"
        static let recordingPill = "recordingPill"
        static let consentLineLanguage = "consentLineLanguage"
        static let customConsentLine = "customConsentLine"
        static let hotkeys = "hotkeys"
        static let disabledMeetingAppIDs = "disabledMeetingAppIDs"
        static let transcriptionLanguage = "transcriptionLanguage"
        static let transcriptionVocabulary = "transcriptionVocabulary"
        static let modelsPath = "modelsPath"
        static let lastLaunchedVersion = "lastLaunchedVersion"
        static let welcomeGuideSeen = "welcomeGuideSeen"
        static let welcomeGuideStep = "welcomeGuideStep"
        static let aiAddress = "aiAddress"
        static let aiModel = "aiModel"
        static let aiConnected = "aiConnected"
        static let aiNotesAutomatic = "aiNotesAutomatic"
    }

    public static let defaultAIModel = "gpt-6-luna"

    // UserDefaults is documented as thread-safe but not annotated Sendable.
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var isEnabled: Bool {
        get { bool(Key.isEnabled, default: true) }
        nonmutating set { defaults.set(newValue, forKey: Key.isEnabled) }
    }

    public var autoRecordMeetings: Bool {
        get { bool(Key.autoRecordMeetings, default: true) }
        nonmutating set { defaults.set(newValue, forKey: Key.autoRecordMeetings) }
    }

    public var storageRootPath: String? {
        get { defaults.string(forKey: Key.storageRootPath) }
        nonmutating set { defaults.set(newValue, forKey: Key.storageRootPath) }
    }

    public var audioRetention: AudioRetention {
        get { raw(Key.audioRetention, default: .days90) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.audioRetention) }
    }

    public var recordingPill: RecordingPillMode {
        get { raw(Key.recordingPill, default: .automatic) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.recordingPill) }
    }

    public var consentLineLanguage: ConsentLanguage {
        get { raw(Key.consentLineLanguage, default: .english) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.consentLineLanguage) }
    }

    public var customConsentLine: String? {
        get { defaults.string(forKey: Key.customConsentLine) }
        nonmutating set { defaults.set(newValue, forKey: Key.customConsentLine) }
    }

    public var effectiveConsentLine: String {
        if let custom = customConsentLine?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return ConsentLine.text(for: consentLineLanguage)
    }

    /// Stored bindings are layered over the defaults; corrupt data yields the defaults.
    public var hotkeys: [HotkeyAction: Hotkey] {
        get {
            var result = Hotkey.defaults
            guard let data = defaults.data(forKey: Key.hotkeys),
                  let stored = try? JSONDecoder().decode([String: Hotkey].self, from: data) else { return result }
            for (name, hotkey) in stored {
                if let action = HotkeyAction(rawValue: name) { result[action] = hotkey }
            }
            return result
        }
        nonmutating set {
            let stored = Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) })
            defaults.set(try? JSONEncoder().encode(stored), forKey: Key.hotkeys)
        }
    }

    public var disabledMeetingAppIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: Key.disabledMeetingAppIDs) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: Key.disabledMeetingAppIDs) }
    }

    public var transcriptionLanguage: TranscriptionLanguage {
        get { raw(Key.transcriptionLanguage, default: .auto) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.transcriptionLanguage) }
    }

    /// Names, products and terms that should be spelled right. Stored without surrounding whitespace.
    public var transcriptionVocabulary: String {
        get { defaults.string(forKey: Key.transcriptionVocabulary) ?? "" }
        nonmutating set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.transcriptionVocabulary) }
    }

    /// Replaces the folder for the speech model files. Set with the `-modelsPath` launch argument.
    public var modelsPath: String? {
        defaults.string(forKey: Key.modelsPath)
    }

    /// The version that ran last, so a new version can be announced once. Nil before the first launch.
    public var lastLaunchedVersion: String? {
        get { defaults.string(forKey: Key.lastLaunchedVersion) }
        nonmutating set { defaults.set(newValue, forKey: Key.lastLaunchedVersion) }
    }

    /// Whether the welcome guide has been shown and closed. It opens by itself at the first launch only.
    public var welcomeGuideSeen: Bool {
        get { bool(Key.welcomeGuideSeen, default: false) }
        nonmutating set { defaults.set(newValue, forKey: Key.welcomeGuideSeen) }
    }

    /// The step the welcome guide is on while it is open; nil when the guide is not open. It lets the guide continue where
    /// it was after the app is restarted.
    public var welcomeGuideStep: String? {
        get { defaults.string(forKey: Key.welcomeGuideStep) }
        nonmutating set { defaults.set(newValue, forKey: Key.welcomeGuideStep) }
    }

    /// The address of the OpenAI-compatible server the person connects to. The API key is not here; it is in the Keychain.
    public var aiAddress: String {
        get { defaults.string(forKey: Key.aiAddress) ?? AIEndpoint.defaultAddress }
        nonmutating set { defaults.set(newValue, forKey: Key.aiAddress) }
    }

    public var aiModel: String {
        get { defaults.string(forKey: Key.aiModel) ?? Self.defaultAIModel }
        nonmutating set { defaults.set(newValue, forKey: Key.aiModel) }
    }

    /// True after a successful Connect, until Disconnect. Nothing is sent to an AI while it is false.
    public var aiConnected: Bool {
        get { bool(Key.aiConnected, default: false) }
        nonmutating set { defaults.set(newValue, forKey: Key.aiConnected) }
    }

    /// Whether notes are written for each meeting whose transcript finishes while an AI is connected.
    public var aiNotesAutomatic: Bool {
        get { bool(Key.aiNotesAutomatic, default: true) }
        nonmutating set { defaults.set(newValue, forKey: Key.aiNotesAutomatic) }
    }

    private func bool(_ key: String, default fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }

    private func raw<Value: RawRepresentable>(_ key: String, default fallback: Value) -> Value where Value.RawValue == String {
        defaults.string(forKey: key).flatMap(Value.init(rawValue:)) ?? fallback
    }
}
