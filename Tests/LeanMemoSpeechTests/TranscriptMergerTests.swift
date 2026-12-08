// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing
@testable import LeanMemoSpeech

@Suite struct TranscriptMergerTests {
    private func mic(_ start: Int, _ end: Int, _ text: String) -> TranscriptSegment {
        TranscriptSegment(track: .microphone, startMs: start, endMs: end, text: text, language: "fi")
    }

    private func system(_ start: Int, _ end: Int, _ text: String) -> TranscriptSegment {
        TranscriptSegment(track: .system, startMs: start, endMs: end, text: text, language: "fi")
    }

    private let sentence = "Käymme tänään läpi uuden äänitesovelluksen aikataulun ja budjetin"

    @Test func microphoneCopyOfTheCallIsDropped() {
        let merged = TranscriptMerger.merge([system(1_000, 5_000, sentence), mic(1_046, 5_046, sentence.lowercased() + ".")])
        #expect(merged == [system(1_000, 5_000, sentence)])
    }

    @Test func copyWithSmallRecognitionDifferencesIsStillDropped() {
        let echo = "käymme tänään läpi uuden äänitesovelluksen aikataulun ja budjettia"
        #expect(TranscriptMerger.merge([system(0, 4_000, sentence), mic(100, 4_100, echo)]).map(\.track) == [.system])
    }

    @Test func realDoubleTalkIsKept() {
        let merged = TranscriptMerger.merge([
            system(0, 4_000, sentence),
            mic(1_000, 3_000, "Odota hetki, minulla on kysymys budjetista")
        ])
        #expect(merged.map(\.track) == [.system, .microphone])
    }

    @Test func sameWordsOutsideTheToleranceAreKept() {
        let merged = TranscriptMerger.merge([system(0, 2_000, sentence), mic(3_501, 5_500, sentence)])
        #expect(merged.count == 2)
        let nearby = TranscriptMerger.merge([system(0, 2_000, sentence), mic(3_499, 5_500, sentence)])
        #expect(nearby.map(\.track) == [.system])
        let before = TranscriptMerger.merge([system(10_000, 12_000, sentence), mic(7_000, 8_501, sentence)])
        #expect(before.map(\.track) == [.system])
    }

    @Test func wordsAreCountedAsAMultiset() {
        // The system says "kyllä" once; the microphone says it three times, so only a third is contained.
        let merged = TranscriptMerger.merge([system(0, 1_000, "kyllä"), mic(0, 1_000, "kyllä kyllä kyllä")])
        #expect(merged.count == 2)
    }

    @Test func containmentComesFromAllOverlappingSystemSegments() {
        let merged = TranscriptMerger.merge([
            system(0, 2_000, "hei kaikki tervetuloa"),
            system(2_100, 4_000, "tämän viikon projektikokoukseen"),
            mic(0, 4_000, "hei kaikki tervetuloa tämän viikon projektikokoukseen")
        ])
        #expect(merged.map(\.track) == [.system, .system])
    }

    @Test func seventyPercentIsTheThreshold() {
        let reference = "yksi kaksi kolme neljä viisi kuusi seitsemän kahdeksan yhdeksän kymmenen"
        // 7 of 10 words contained: dropped. 6 of 10: kept.
        let seven = "yksi kaksi kolme neljä viisi kuusi seitsemän muu muuta muita"
        let six = "yksi kaksi kolme neljä viisi kuusi muu muuta muita muitakin"
        #expect(TranscriptMerger.merge([system(0, 5_000, reference), mic(0, 5_000, seven)]).map(\.track) == [.system])
        #expect(TranscriptMerger.merge([system(0, 5_000, reference), mic(0, 5_000, six)]).count == 2)
    }

    @Test func shortMicrophoneSegmentsNeedFullContainment() {
        #expect(TranscriptMerger.merge([system(0, 2_000, "joo selvä"), mic(0, 1_000, "Joo.")]).map(\.track) == [.system])
        #expect(TranscriptMerger.merge([system(0, 2_000, "joo selvä"), mic(0, 1_000, "Joo selvä!")]).map(\.track) == [.system])
        // One of two words is 50 %, below the full containment short segments need.
        #expect(TranscriptMerger.merge([system(0, 2_000, "joo selvä"), mic(0, 1_000, "joo ehkä")]).count == 2)
        // Three words with two contained is 67 %: kept, as it is below 70 %.
        #expect(TranscriptMerger.merge([system(0, 2_000, "joo selvä"), mic(0, 1_000, "joo selvä ehkä")]).count == 2)
    }

    @Test func diacriticsStayDistinct() {
        let merged = TranscriptMerger.merge([system(0, 2_000, "mäki"), mic(0, 1_000, "maki")])
        #expect(merged.count == 2)
        #expect(TranscriptMerger.words(in: "Ääni, ÖLJY – a o") == ["ääni", "öljy", "a", "o"])
        #expect(TranscriptMerger.merge([system(0, 2_000, "tämä on äidin"), mic(0, 1_000, "tama on aidin")]).count == 2)
    }

    @Test func composedAndDecomposedLettersAreTheSame() {
        let decomposed = "ma\u{0308}ki"
        #expect(TranscriptMerger.merge([system(0, 2_000, "mäki"), mic(0, 1_000, decomposed)]).map(\.track) == [.system])
    }

    @Test func apostrophesJoinWordsAndOtherPunctuationSeparatesThem() {
        #expect(TranscriptMerger.words(in: "Don't stop—believing, 3.5 ‘ok’!") == ["dont", "stop", "believing", "3", "5", "ok"])
    }

    @Test func emptyAndTagSegmentsAreDropped() {
        let merged = TranscriptMerger.merge([
            system(0, 1_000, "  \n "),
            system(1_000, 2_000, "[BLANK_AUDIO]"),
            system(2_000, 3_000, " [Music] "),
            mic(3_000, 4_000, "(music)"),
            mic(4_000, 5_000, "(Music) [Applause]"),
            system(5_000, 6_000, "[Music] mutta puhetta"),
            mic(6_000, 7_000, "  Hei  ")
        ])
        #expect(merged.map(\.text) == ["[Music] mutta puhetta", "Hei"])
    }

    @Test func unclosedBracketIsSpeech() {
        #expect(TranscriptMerger.merge([mic(0, 1_000, "[hei")]).count == 1)
    }

    @Test func sortedByStartWithSystemBeforeMicrophoneOnTies() {
        let merged = TranscriptMerger.merge([
            mic(5_000, 6_000, "kolme asiaa"),
            mic(0, 1_000, "ensimmäinen asia"),
            system(0, 2_000, "toinen eri lause"),
            system(5_000, 6_000, "täysin muuta puhetta"),
            system(3_000, 4_000, "neljäs lause tässä")
        ])
        #expect(merged.map(\.text) == ["toinen eri lause", "ensimmäinen asia", "neljäs lause tässä", "täysin muuta puhetta", "kolme asiaa"])
    }

    @Test func equalStartsOnTheSameTrackKeepTheirOrder() {
        let merged = TranscriptMerger.merge([system(0, 1_000, "a b c"), system(0, 1_000, "d e f"), system(0, 500, "g h i")])
        #expect(merged.map(\.text) == ["a b c", "d e f", "g h i"])
    }

    @Test func microphoneSegmentWithoutWordsIsKept() {
        #expect(TranscriptMerger.merge([system(0, 1_000, "hei"), mic(0, 1_000, "...")]).count == 2)
    }

    @Test func noSystemTrackKeepsEverything() {
        let segments = [mic(0, 1_000, "yksi kaksi kolme"), mic(1_000, 2_000, "yksi kaksi kolme")]
        #expect(TranscriptMerger.merge(segments) == segments)
    }
}
