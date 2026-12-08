// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct SearchQueryTests {
    @Test func splitsOnAnyWhitespaceAndKeepsTheOrder() {
        let query = SearchQuery("  budget \t plan\nQ4  ")
        #expect(query.terms == ["budget", "plan", "Q4"])
        #expect(query.indexedTerms == ["budget", "plan"])
        #expect(!query.isEmpty)
    }

    @Test func emptyAndBlankTextHaveNoTerms() {
        #expect(SearchQuery("").isEmpty)
        #expect(SearchQuery(" \n\t ").isEmpty)
        #expect(SearchQuery("").indexedTerms.isEmpty)
    }

    @Test func termsShorterThanThreeCharactersAreNotIndexed() {
        #expect(SearchQuery("ab").indexedTerms.isEmpty)
        #expect(SearchQuery("ab abc").indexedTerms == ["abc"])
        // Characters, not bytes or scalars: two letters with accents are still two characters.
        #expect(SearchQuery("äö").indexedTerms.isEmpty)
        #expect(SearchQuery("äöå").indexedTerms == ["äöå"])
        #expect(SearchQuery("🙂🙂🙂").indexedTerms == ["🙂🙂🙂"])
    }

    @Test func titleMatchNeedsEveryTermIgnoringCaseAndDiacritics() {
        #expect(SearchQuery("budget kick").matchesTitle("Budget kickoff"))
        #expect(SearchQuery("kick budget").matchesTitle("Budget kickoff"))
        #expect(!SearchQuery("budget review").matchesTitle("Budget kickoff"))
        #expect(SearchQuery("resume").matchesTitle("Résumé"))
        #expect(SearchQuery("ÄÄNI").matchesTitle("Äänitys"))
        #expect(SearchQuery("").matchesTitle("anything"))
        #expect(SearchQuery("q").matchesTitle("Q4 plan"))
    }

    @Test func matchExpressionQuotesEveryTerm() {
        #expect(SearchQuery("budget plan").matchExpression == "\"budget\" AND \"plan\"")
        #expect(SearchQuery("say \"hi\" ab").matchExpression == "\"say\" AND \"\"\"hi\"\"\"")
        #expect(SearchQuery("ab").matchExpression.isEmpty)
    }

    @Test func rangesFindEveryTermIgnoringCaseAndDiacritics() {
        let text = "Résumé of the Budget, the budget again"
        let found = TextMatches.ranges(in: text, terms: ["resume", "BUDGET"]).map { String(text[$0]) }
        #expect(found == ["Résumé", "Budget", "budget"])
    }

    @Test func overlappingRangesAreJoined() {
        let text = "the budgetary plan"
        let found = TextMatches.ranges(in: text, terms: ["budget", "dgetar", "plan"]).map { String(text[$0]) }
        #expect(found == ["budgetar", "plan"])
        #expect(TextMatches.ranges(in: text, terms: []).isEmpty)
        #expect(TextMatches.ranges(in: text, terms: [""]).isEmpty)
        #expect(TextMatches.ranges(in: "", terms: ["a"]).isEmpty)
    }

    @Test func containsNeedsEveryTerm() {
        #expect(TextMatches.contains("Pricing is settled", allOf: ["pric", "SETTLED"]))
        #expect(!TextMatches.contains("Pricing is settled", allOf: ["pric", "budget"]))
        #expect(TextMatches.contains("anything", allOf: []))
    }

    @Test func aShortTextIsKeptWhole() {
        let snippet = SearchSnippet.make(text: "Pricing is settled.", terms: ["settled"])
        #expect(snippet.text == "Pricing is settled.")
        #expect(snippet.ranges.map { String(snippet.text[$0]) } == ["settled"])
    }

    @Test func aLongTextIsCutAroundTheFirstTermAtWordBoundaries() {
        let text = "We spent a long time on the agenda before anyone mentioned the budget for the next financial year, and then we ran out of time for the remaining items."
        let snippet = SearchSnippet.make(text: text, terms: ["budget"])
        #expect(snippet.text.hasPrefix("…"))
        #expect(snippet.text.hasSuffix("…"))
        #expect(snippet.text.count <= SearchSnippet.length + 2)
        #expect(snippet.ranges.map { String(snippet.text[$0]) } == ["budget"])
        let body = snippet.text.dropFirst().dropLast()
        #expect(text.contains(body))
        #expect(!body.hasPrefix(" ") && !body.hasSuffix(" "))
        // Whole words only.
        #expect(text.contains(" " + body + " ") || text.contains(" " + body + ",") || text.contains(" " + body))
    }

    @Test func aTermAtTheStartOrEndOfALongTextCutsOnlyOneSide() {
        let filler = String(repeating: "lorem ipsum dolor sit amet ", count: 8)
        let atStart = SearchSnippet.make(text: "budget " + filler, terms: ["budget"])
        #expect(!atStart.text.hasPrefix("…"))
        #expect(atStart.text.hasSuffix("…"))
        let atEnd = SearchSnippet.make(text: filler + "budget", terms: ["budget"])
        #expect(atEnd.text.hasPrefix("…"))
        #expect(!atEnd.text.hasSuffix("…"))
        #expect(atEnd.text.hasSuffix("budget"))
        #expect(atEnd.ranges.count == 1)
    }

    @Test func everyTermInsideTheSnippetIsLocated() {
        let text = "Pricing is settled. We’re going with the annual plan at the lower tier, and I’ll send the figures today after the call."
        let snippet = SearchSnippet.make(text: text, terms: ["annual", "figures"])
        let found = snippet.ranges.map { String(snippet.text[$0]) }
        #expect(found.first == "annual")
        #expect(found.contains("figures") == snippet.text.contains("figures"))
    }

    @Test func aTermLongerThanTheWindowIsNeverCut() {
        let word = String(repeating: "x", count: 120)
        let snippet = SearchSnippet.make(text: "before \(word) after", terms: [word])
        #expect(snippet.ranges.map { String(snippet.text[$0]) } == [word])
    }

    @Test func newlinesBecomeSpaces() {
        let snippet = SearchSnippet.make(text: "first line\nsecond budget line", terms: ["budget"])
        #expect(snippet.text == "first line second budget line")
    }

    @Test func aTextWithoutAnyTermStartsFromTheBeginning() {
        let text = String(repeating: "word ", count: 40)
        let snippet = SearchSnippet.make(text: text, terms: ["zzz"])
        #expect(snippet.ranges.isEmpty)
        #expect(snippet.text.hasPrefix("word"))
        #expect(snippet.text.hasSuffix("…"))
    }
}
