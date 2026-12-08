// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing

@testable import BakeoffCore

struct NormalizerTests {
    @Test func lowercasesAndStripsPunctuation() {
        #expect(TextNormalizer.normalize("Hei, maailma! Mitä kuuluu?") == "hei maailma mitä kuuluu")
    }

    @Test func keepsFinnishLetters() {
        #expect(TextNormalizer.normalize("ÄÄNI ÖLJY Åland") == "ääni öljy åland")
    }

    @Test func composesDecomposedLetters() {
        let decomposed = "a\u{0308}a\u{0308}ni"
        #expect(TextNormalizer.normalize(decomposed) == "ääni")
        #expect(TextNormalizer.normalize(decomposed).unicodeScalars.count == 4)
    }

    @Test func keepsDigitsAndSplitsAtSeparators() {
        #expect(TextNormalizer.normalize("Kokous klo 10:30, hinta 1.250 €.") == "kokous klo 10 30 hinta 1 250")
    }

    @Test func keepsApostropheInsideWordsOnly() {
        #expect(TextNormalizer.normalize("Don't stop 'quoted' it\u{2019}s") == "don't stop quoted it's")
    }

    @Test func handlesMixedFinnishAndEnglish() {
        #expect(
            TextNormalizer.normalize("Meidän roadmap on \"agile\" – eikö niin?") == "meidän roadmap on agile eikö niin")
    }

    @Test func collapsesWhitespace() {
        #expect(TextNormalizer.normalize("  yksi \n\t kaksi   ") == "yksi kaksi")
        #expect(TextNormalizer.normalize("...").isEmpty)
    }
}

struct ErrorRateTests {
    @Test func identicalTextHasNoErrors() {
        let counts = ErrorRates.wordErrors(reference: "Hei maailma.", hypothesis: "hei maailma")
        #expect(counts == ErrorCounts(referenceLength: 2))
        #expect(counts.rate == 0)
    }

    @Test func countsSubstitutionDeletionAndInsertion() {
        let substitution = ErrorRates.wordErrors(reference: "a b c", hypothesis: "a x c")
        #expect(substitution == ErrorCounts(substitutions: 1, referenceLength: 3))
        let deletion = ErrorRates.wordErrors(reference: "a b c", hypothesis: "a c")
        #expect(deletion == ErrorCounts(deletions: 1, referenceLength: 3))
        let insertion = ErrorRates.wordErrors(reference: "a c", hypothesis: "a b c")
        #expect(insertion == ErrorCounts(insertions: 1, referenceLength: 2))
        #expect(insertion.rate == 0.5)
    }

    @Test func allWrongIsFullSubstitution() {
        let counts = ErrorRates.wordErrors(reference: "yksi kaksi kolme", hypothesis: "a b c")
        #expect(counts.substitutions == 3)
        #expect(counts.rate == 1)
    }

    @Test func emptyHypothesisDeletesEverything() {
        let counts = ErrorRates.wordErrors(reference: "yksi kaksi", hypothesis: "")
        #expect(counts == ErrorCounts(deletions: 2, referenceLength: 2))
        #expect(counts.rate == 1)
    }

    @Test func emptyReference() {
        #expect(ErrorRates.wordErrors(reference: "", hypothesis: "").rate == 0)
        let counts = ErrorRates.wordErrors(reference: "", hypothesis: "yksi kaksi")
        #expect(counts == ErrorCounts(insertions: 2, referenceLength: 0))
        #expect(counts.rate == 1)
    }

    @Test func rateCanExceedOne() {
        #expect(ErrorRates.wordErrors(reference: "a", hypothesis: "b c d").rate == 3)
    }

    @Test func characterErrorsIgnoreWordBoundaries() {
        let split = ErrorRates.characterErrors(reference: "talo kauppa", hypothesis: "talokauppa")
        #expect(split.edits == 0)
        let wrong = ErrorRates.characterErrors(reference: "kissa", hypothesis: "kissä")
        #expect(wrong == ErrorCounts(substitutions: 1, referenceLength: 5))
        #expect(wrong.rate == 0.2)
    }

    @Test func characterErrorsCountMissingCharacters() {
        let counts = ErrorRates.characterErrors(reference: "ääni", hypothesis: "äni")
        #expect(counts == ErrorCounts(deletions: 1, referenceLength: 4))
    }

    @Test func countsAddUp() {
        let sum = ErrorCounts(substitutions: 1, deletions: 2, insertions: 3, referenceLength: 10)
            + ErrorCounts(substitutions: 1, referenceLength: 5)
        #expect(sum == ErrorCounts(substitutions: 2, deletions: 2, insertions: 3, referenceLength: 15))
        #expect(sum.edits == 7)
    }
}

struct TermAccuracyTests {
    @Test func countsExactCaseInsensitiveMatches() {
        let score = TermAccuracy.score(
            terms: ["Nokia", "Mikko Virtanen"], reference: "Mikko Virtanen kertoi Nokia-projektista.",
            hypothesis: "mikko virtanen kertoi nokia projektista")
        #expect(score == TermScore(expected: 2, found: 2))
        #expect(score.rate == 1)
    }

    @Test func missedTermLowersScore() {
        let score = TermAccuracy.score(terms: ["Nokia", "Wärtsilä"], reference: "Nokia ja Wärtsilä", hypothesis: "Nokia ja Vartsila")
        #expect(score == TermScore(expected: 2, found: 1))
    }

    @Test func countsPerOccurrenceInReference() {
        let score = TermAccuracy.score(terms: ["Ilo"], reference: "Ilo ja Ilo ja Ilo", hypothesis: "Ilo ja ilo")
        #expect(score == TermScore(expected: 3, found: 2))
    }

    @Test func extraOccurrencesInHypothesisDoNotCountTwice() {
        let score = TermAccuracy.score(terms: ["Ilo"], reference: "Ilo", hypothesis: "Ilo Ilo Ilo")
        #expect(score == TermScore(expected: 1, found: 1))
    }

    @Test func inflectedFormIsNotAMatch() {
        let score = TermAccuracy.score(terms: ["Nokia"], reference: "Nokia", hypothesis: "Nokialla")
        #expect(score == TermScore(expected: 1, found: 0))
    }

    @Test func ignoresTermsAbsentFromReferenceAndBlankLines() {
        let score = TermAccuracy.score(terms: ["Nokia", "  ", "Ericsson"], reference: "Nokia", hypothesis: "Nokia")
        #expect(score == TermScore(expected: 1, found: 1))
        #expect(TermAccuracy.score(terms: ["Ericsson"], reference: "Nokia", hypothesis: "Nokia").rate == nil)
    }

    @Test func matchesAcrossNormalisationForms() {
        let decomposed = "Ha\u{0308}meenlinna"
        let score = TermAccuracy.score(terms: ["Hämeenlinna"], reference: "Hämeenlinna", hypothesis: decomposed)
        #expect(score == TermScore(expected: 1, found: 1))
    }
}

struct SilenceTests {
    private func samples(_ pattern: [(seconds: Double, amplitude: Float)]) -> [Float] {
        pattern.flatMap { [Float](repeating: $0.amplitude, count: Int($0.seconds * 16_000)) }
    }

    @Test func findsLongSilenceBetweenSpeech() {
        let audio = samples([(3, 0.1), (5, 0), (3, 0.1)])
        let spans = Silence.silentSpans(samples: audio)
        #expect(spans.count == 1)
        #expect(abs(spans[0].lowerBound - 3) < 0.05)
        #expect(abs(spans[0].upperBound - 8) < 0.05)
    }

    @Test func ignoresShortSilence() {
        #expect(Silence.silentSpans(samples: samples([(3, 0.1), (1.5, 0), (3, 0.1)])).isEmpty)
    }

    @Test func quietNoiseBelowThresholdIsSilent() {
        #expect(Silence.silentSpans(samples: samples([(4, 0.001)])).count == 1)
        #expect(Silence.silentSpans(samples: samples([(4, 0.01)])).isEmpty)
    }

    @Test func silenceAtTheEndIsClosed() {
        let spans = Silence.silentSpans(samples: samples([(2, 0.1), (3, 0)]))
        #expect(spans.count == 1)
        #expect(abs(spans[0].upperBound - 5) < 0.05)
    }

    @Test func emptyAudioHasNoSpans() {
        #expect(Silence.silentSpans(samples: []).isEmpty)
    }

    @Test func countsWordsOnlyInSegmentsInsideSilence() {
        let spans = [3.0...8.0]
        let segments = [
            Segment(start: 0, end: 2.9, text: "puhetta tässä"),
            Segment(start: 3.5, end: 6, text: "kiitos kun katsoitte"),
            Segment(start: 7, end: 9, text: "osittain ulkona"),
        ]
        #expect(Silence.wordsInSilence(segments: segments, spans: spans) == 3)
        #expect(Silence.wordsInSilence(segments: segments, spans: []) == 0)
    }

    @Test func validatesTimestamps() {
        let good = [Segment(start: 0, end: 2, text: "a"), Segment(start: 2, end: 4, text: "b")]
        #expect(Silence.timestampsUsable(segments: good, duration: 4))
        #expect(!Silence.timestampsUsable(segments: [], duration: 4))
        #expect(!Silence.timestampsUsable(segments: good.reversed(), duration: 4))
        #expect(!Silence.timestampsUsable(segments: [Segment(start: 3, end: 2, text: "a")], duration: 4))
        #expect(!Silence.timestampsUsable(segments: [Segment(start: 0, end: 9, text: "a")], duration: 4))
    }
}
