// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import SwiftUI

enum UIResources {
    /// The packaged app carries the resource bundle in `Contents/Resources`; a development build falls back to SwiftPM's own lookup.
    static let bundle: Bundle = {
        if let url = Bundle.main.resourceURL?.appending(path: "LeanMemo_LeanMemoUI.bundle"), let bundle = Bundle(url: url) {
            return bundle
        }
        return Bundle.module
    }()
}

/// Localised strings for the UI module, resolved for an explicit locale so any language can be rendered.
public enum L10n {
    public static func string(_ key: String, _ arguments: CVarArg..., locale: Locale = .current) -> String {
        string(key, arguments: arguments, locale: locale)
    }

    static func string(_ key: String, arguments: [CVarArg], locale: Locale) -> String {
        let format = localizedBundle(for: locale).localizedString(forKey: key, value: nil, table: nil)
        return arguments.isEmpty ? format : String(format: format, locale: locale, arguments: arguments)
    }

    /// A string whose wording depends on `count`, from the `Plurals` table; the languages' plural rules choose the form.
    public static func plural(_ key: String, count: Int, locale: Locale = .current) -> String {
        let format = localizedBundle(for: locale).localizedString(forKey: key, value: nil, table: "Plurals")
        return String(format: format, locale: locale, count)
    }

    private static func localizedBundle(for locale: Locale) -> Bundle {
        let bundle = UIResources.bundle
        let match = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: [locale.identifier]).first
        guard let match, let path = bundle.path(forResource: match, ofType: "lproj"), let localized = Bundle(path: path) else {
            return bundle
        }
        return localized
    }
}

/// Looks up strings for the locale of the view's environment.
struct Strings: DynamicProperty {
    @Environment(\.locale) private var locale

    func plural(_ key: String, count: Int) -> String {
        L10n.plural(key, count: count, locale: locale)
    }

    func callAsFunction(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, arguments: arguments, locale: locale)
    }
}
