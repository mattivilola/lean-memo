// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import Testing
@testable import LeanMemoCore

@Suite struct ScreenThumbnailTests {
    private let cells = ScreenThumbnail.width * ScreenThumbnail.height

    @Test func thumbnailsOfTheSameScreenDoNotDiffer() {
        #expect(thumbnail(80).differingShare(from: thumbnail(80)) == 0)
    }

    @Test func theShareIsTheFractionOfCellsThatDiffer() {
        let share = thumbnail(80, differing: cells / 4).differingShare(from: thumbnail(80))
        #expect(share == 0.25)
        #expect(thumbnail(80).differingShare(from: thumbnail(200)) == 1)
    }

    @Test func aCellDiffersOnlyBeyondTheTolerance() {
        let tolerance = ScreenThumbnail.Difference.cellTolerance
        let base = thumbnail(100)
        #expect(thumbnail(UInt8(100 + tolerance)).differingShare(from: base) == 0)
        #expect(thumbnail(UInt8(100 + tolerance + 1)).differingShare(from: base) == 1)
        #expect(thumbnail(UInt8(100 - tolerance - 1)).differingShare(from: base) == 1)
    }

    @Test func theShareIsTheSameBothWays() {
        let first = thumbnail(30, differing: 300)
        let second = thumbnail(30)
        #expect(first.differingShare(from: second) == second.differingShare(from: first))
    }

    @Test func theScreenHasChangedFromEightPercentOfTheCells() {
        let threshold = ScreenThumbnail.Difference.changedShare
        let below = Int((threshold * Double(cells)).rounded(.up)) - 1
        #expect(!thumbnail(differing: below).hasChanged(from: thumbnail()))
        #expect(thumbnail(differing: below + 1).hasChanged(from: thumbnail()))
    }

    @Test func theScreenLooksTheSameUnderTwoPercentOfTheCells() {
        let threshold = ScreenThumbnail.Difference.sameShare
        let below = Int((threshold * Double(cells)).rounded(.up)) - 1
        #expect(thumbnail(differing: below).looksSame(as: thumbnail()))
        #expect(!thumbnail(differing: below + 1).looksSame(as: thumbnail()))
    }

    @Test func theThresholdsAreTheOnesTheOwnerChose() {
        #expect(ScreenThumbnail.Difference.changedShare == 0.08)
        #expect(ScreenThumbnail.Difference.sameShare == 0.02)
    }

    @Test func aThumbnailNeedsExactlyOneBrightnessPerCell() {
        #expect(ScreenThumbnail(brightness: []) == nil)
        #expect(ScreenThumbnail(brightness: [UInt8](repeating: 0, count: cells - 1)) == nil)
        #expect(ScreenThumbnail(brightness: [UInt8](repeating: 0, count: cells)) != nil)
    }

    @Test func aPictureIsScaledToAGreyscaleThumbnail() throws {
        let thumbnail = try #require(ScreenThumbnail(image: makeImage(width: 640, height: 360, red: 1)))
        #expect(thumbnail.brightness.count == cells)
        // The solid colour is brighter than black and darker than white, and the same everywhere.
        let first = try #require(thumbnail.brightness.first)
        #expect(first > 20 && first < 235)
        #expect(thumbnail.brightness.allSatisfy { abs(Int($0) - Int(first)) <= 2 })
    }

    @Test func twoDifferentPicturesDiffer() throws {
        let dark = try #require(ScreenThumbnail(image: makeImage(red: 0)))
        let light = try #require(ScreenThumbnail(image: makeImage(red: 1)))
        let again = try #require(ScreenThumbnail(image: makeImage(red: 0)))
        #expect(dark.looksSame(as: again))
        #expect(dark.differingShare(from: light) == 1)
    }
}
