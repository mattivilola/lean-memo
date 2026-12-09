// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoUI

@Suite struct AttendeeLineTests {
    private let english = Locale(identifier: "en")
    private let names = ["Anna Virtanen", "Jorge Ruiz", "Mia Lindqvist", "Sam Okafor", "Lee Chen"]

    @Test func noNamesGiveNoLine() {
        #expect(AttendeeLine.text(for: [], locale: english) == nil)
    }

    @Test func upToThreeNamesAreAllListed() {
        #expect(AttendeeLine.text(for: Array(names.prefix(1)), locale: english) == "With Anna Virtanen")
        #expect(AttendeeLine.text(for: Array(names.prefix(2)), locale: english) == "With Anna Virtanen and Jorge Ruiz")
        #expect(AttendeeLine.text(for: Array(names.prefix(3)), locale: english) == "With Anna Virtanen, Jorge Ruiz and Mia Lindqvist")
    }

    @Test func moreThanThreeNamesListTwoAndCountTheOthers() {
        #expect(AttendeeLine.text(for: Array(names.prefix(4)), locale: english) == "With Anna Virtanen, Jorge Ruiz and 2 others")
        #expect(AttendeeLine.text(for: names, locale: english) == "With Anna Virtanen, Jorge Ruiz and 3 others")
    }

    @Test(arguments: ["en", "fi", "es"]) func everyLanguageFillsEveryPlaceholder(language: String) {
        let locale = Locale(identifier: language)
        for count in 1...6 {
            let text = AttendeeLine.text(for: Array((names + ["Extra One"]).prefix(count)), locale: locale)
            #expect(text?.contains("%") == false && text?.contains("library.attendees") == false, "\(language) \(count): \(text ?? "nil")")
            #expect(text?.contains("Anna Virtanen") == true)
        }
    }
}
