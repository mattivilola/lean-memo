// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The people invited to the calendar event of a recording, as one line: "With Anna Virtanen, Jorge Ruiz and 3 others".
enum AttendeeLine {
    /// Up to three names are listed; more than that, two names and how many others there are. Nil when there are no names.
    static func text(for names: [String], locale: Locale) -> String? {
        switch names.count {
        case 0:
            return nil
        case 1:
            return L10n.string("library.attendees.one", names[0], locale: locale)
        case 2:
            return L10n.string("library.attendees.two", names[0], names[1], locale: locale)
        case 3:
            return L10n.string("library.attendees.three", names[0], names[1], names[2], locale: locale)
        default:
            let others = L10n.plural("library.attendees.others", count: names.count - 2, locale: locale)
            return L10n.string("library.attendees.three", names[0], names[1], others, locale: locale)
        }
    }
}
