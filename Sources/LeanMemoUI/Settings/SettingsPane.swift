// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general, meetings, recording, transcription, ai, storage, shortcuts, privacy, license, about

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .general: "gearshape"
        case .meetings: "video"
        case .recording: "waveform"
        case .transcription: "captions.bubble"
        case .ai: "sparkles"
        case .storage: "internaldrive"
        case .shortcuts: "keyboard"
        case .privacy: "hand.raised"
        case .license: "key"
        case .about: "info.circle"
        }
    }

    public func title(locale: Locale = .current) -> String {
        L10n.string("settings.pane.\(rawValue)", locale: locale)
    }
}

public enum SettingsLayout {
    /// The width of every pane; the height follows the content.
    public static let paneWidth: CGFloat = 520
    /// The width of the Settings window, in every language: wide enough for the tabs of all the panes, so none hides behind the
    /// toolbar's overflow chevron. The widest set of tabs measured, the Spanish one, needs 693. The panes are centred in the window.
    public static let windowWidth: CGFloat = 740
}

struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .frame(width: SettingsLayout.paneWidth)
            .fixedSize(horizontal: false, vertical: true)
            .tint(BrandColor.accent)
    }
}
