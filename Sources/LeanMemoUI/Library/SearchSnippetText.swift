// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

enum SearchSnippetText {
    /// The snippet as one `Text` whose found terms are semibold in the primary colour; the rest takes the style of the caller.
    static func make(_ snippet: SearchSnippet) -> Text {
        var text = Text(verbatim: "")
        var cursor = snippet.text.startIndex
        for range in snippet.ranges {
            let before = String(snippet.text[cursor..<range.lowerBound])
            let term = Text(verbatim: String(snippet.text[range])).fontWeight(.semibold).foregroundStyle(.primary)
            text = Text("\(text)\(before)\(term)")
            cursor = range.upperBound
        }
        return Text("\(text)\(String(snippet.text[cursor...]))")
    }
}
