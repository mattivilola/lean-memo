// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation

/// A small greyscale picture of a display, used to tell whether the screen has changed.
public struct ScreenThumbnail: Equatable, Sendable {
    public static let width = 64
    public static let height = 36

    /// How the difference between two thumbnails is judged. All the numbers are here.
    public enum Difference {
        /// A cell differs when its brightness (0 to 255) is further apart than this.
        public static let cellTolerance = 16
        /// The screen has changed when at least this share of the cells differs.
        public static let changedShare = 0.08
        /// The screen looks the same when less than this share of the cells differs.
        public static let sameShare = 0.02
    }

    /// The brightness of each cell, row by row, `width` by `height`.
    public let brightness: [UInt8]

    /// Nil when `brightness` is not `width` by `height` cells.
    public init?(brightness: [UInt8]) {
        guard brightness.count == Self.width * Self.height else { return nil }
        self.brightness = brightness
    }

    /// Scales `image` down to a thumbnail. Nil when the picture cannot be drawn.
    public init?(image: CGImage) {
        var cells = [UInt8](repeating: 0, count: Self.width * Self.height)
        let drawn = cells.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: Self.width, height: Self.height, bitsPerComponent: 8, bytesPerRow: Self.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
            return true
        }
        guard drawn else { return nil }
        brightness = cells
    }

    /// The share of the cells, from 0 to 1, whose brightness differs from the same cell of `other` by more than the tolerance.
    public func differingShare(from other: ScreenThumbnail) -> Double {
        var differing = 0
        for index in brightness.indices where abs(Int(brightness[index]) - Int(other.brightness[index])) > Difference.cellTolerance {
            differing += 1
        }
        return Double(differing) / Double(brightness.count)
    }

    public func hasChanged(from other: ScreenThumbnail) -> Bool {
        differingShare(from: other) >= Difference.changedShare
    }

    public func looksSame(as other: ScreenThumbnail) -> Bool {
        differingShare(from: other) < Difference.sameShare
    }
}
