// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Testing
@testable import LeanMemoSpeech

@Suite struct WindowPlannerTests {
    /// A 1000-sample window limit, searching the last 400 samples in frames of 100.
    private let planner = WindowPlanner(maxWindowSamples: 1_000, searchSamples: 400, frameSamples: 100, silencePeak: 0.001)

    private func loud(_ count: Int, level: Float = 0.5) -> [Float] {
        (0..<count).map { $0 % 2 == 0 ? level : -level }
    }

    @Test func defaultsMatchTheDesign() {
        let planner = WindowPlanner()
        #expect(planner.maxWindowSamples == 4_800_000)
        #expect(planner.searchSamples == 320_000)
        #expect(planner.frameSamples == 1_600)
        #expect(planner.silencePeak == 0.001)
    }

    @Test func shortInputAtTheEndIsOneWindow() {
        #expect(planner.windowLength(in: loud(700), endOfInput: true) == 700)
        #expect(planner.windowLength(in: loud(1_000), endOfInput: true) == 1_000)
        #expect(planner.windowLength(in: [], endOfInput: true) == 0)
    }

    @Test func cutsInTheMiddleOfTheQuietestFrameInTheLastSearchSpan() {
        var samples = loud(1_500)
        // Frames in the search span [600, 1000) start at 600, 700, 800, 900. Make the one at 700 quiet.
        for index in 700..<800 { samples[index] = 0.01 }
        // A quieter frame before the span must be ignored.
        for index in 100..<200 { samples[index] = 0 }
        #expect(planner.windowLength(in: samples, endOfInput: false) == 750)
        #expect(planner.windowLength(in: samples, endOfInput: true) == 750)
    }

    @Test func equallyQuietFramesCutAtTheLatest() {
        var samples = loud(1_200)
        for index in 600..<1_000 { samples[index] = 0 }
        for index in 600..<700 { samples[index] = 0.3 }
        #expect(planner.windowLength(in: samples, endOfInput: false) == 950)
    }

    @Test func noQuieterPointCutsAtTheHardLimit() {
        #expect(planner.windowLength(in: loud(1_300), endOfInput: false) == 1_000)
        #expect(planner.windowLength(in: [Float](repeating: 0, count: 1_300), endOfInput: false) == 1_000)
    }

    @Test func cutNeverLeavesTheLimit() {
        var samples = loud(5_000)
        for index in 1_000..<1_100 { samples[index] = 0 }
        let length = planner.windowLength(in: samples, endOfInput: false)
        #expect((600...1_000).contains(length))
    }

    @Test func silenceIsDecidedByPeak() {
        #expect(planner.isSilent([Float](repeating: 0, count: 500)[...]))
        #expect(planner.isSilent([Float](repeating: 0.0009, count: 500)[...]))
        #expect(planner.isSilent([Float](repeating: -0.0009, count: 500)[...]))
        #expect(!planner.isSilent([Float](repeating: 0.0011, count: 500)[...]))
        var oneClick = [Float](repeating: 0, count: 500)
        oneClick[250] = -0.2
        #expect(!planner.isSilent(oneClick[...]))
        #expect(planner.isSilent([]))
    }

    @Test func silenceCheckWorksOnASliceOfALargerBuffer() {
        var samples = [Float](repeating: 0, count: 1_000)
        samples[900] = 0.5
        #expect(planner.isSilent(samples[0..<800]))
        #expect(!planner.isSilent(samples[800..<1_000]))
    }
}
