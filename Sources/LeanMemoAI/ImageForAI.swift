// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageForAIError: Error, Equatable, Sendable {
    /// The file is missing or is not a picture.
    case unreadable
    case encodingFailed
}

/// Turns a stored screenshot into the JPEG data that is sent to the AI.
public enum ImageForAI {
    /// The longest side of the picture that is sent, in pixels. A smaller picture is sent as it is.
    public static let maxLongSide = 2_048
    public static let quality = 0.8

    /// The picture in the file at `url` as JPEG, no larger than `maxLongSide` on its longer side.
    @concurrent public static func jpegData(forFileAt url: URL) async throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw ImageForAIError.unreadable }
        let image: CGImage?
        if max(width, height) > maxLongSide {
            image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxLongSide,
                ] as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image else { throw ImageForAIError.unreadable }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImageForAIError.encodingFailed
        }
        // A JPEG has no transparency; a picture that has some is laid on white.
        CGImageDestinationAddImage(
            destination, image,
            [
                kCGImageDestinationLossyCompressionQuality: quality,
                kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1),
            ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageForAIError.encodingFailed }
        return data as Data
    }
}
