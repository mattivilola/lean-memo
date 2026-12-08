// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ScreenshotEncodingError: Error, Equatable {
    case encodingFailed
    case unreadable
}

/// Screenshots are stored as HEIC. The image keeps its colour space, so the file carries the display's profile.
enum ScreenshotEncoding {
    static let quality = 0.8

    @concurrent static func heicData(for image: CGImage) async throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else {
            throw ScreenshotEncodingError.encodingFailed
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ScreenshotEncodingError.encodingFailed }
        return data as Data
    }

    @concurrent static func image(at url: URL) async throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ScreenshotEncodingError.unreadable
        }
        return image
    }
}
