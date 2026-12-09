// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LeanMemoAI

@Suite struct ImageForAITests {
    /// A picture of the given size in a file of the given type, drawn in code. `opaque` false gives it a transparent corner.
    private func picture(width: Int, height: Int, type: UTType = .png, opaque: Bool = true, in directory: URL) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if opaque {
            context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let image = try #require(context.makeImage())
        let url = directory.appending(path: "\(UUID().uuidString).\(type.preferredFilenameExtension ?? "bin")")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    private func size(of jpeg: Data) throws -> (width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (
            try #require(properties[kCGImagePropertyPixelWidth] as? Int), try #require(properties[kCGImagePropertyPixelHeight] as? Int)
        )
    }

    @Test func aBigPictureIsScaledSoItsLongSideIsTheLimit() async throws {
        try await withTemporaryDirectory { directory in
            let url = try picture(width: 4_096, height: 2_304, in: directory)
            let jpeg = try await ImageForAI.jpegData(forFileAt: url)
            let (width, height) = try size(of: jpeg)
            #expect(width == ImageForAI.maxLongSide)
            #expect(abs(Double(height) - 1_152) <= 1)
        }
    }

    @Test func aTallPictureIsScaledByItsHeight() async throws {
        try await withTemporaryDirectory { directory in
            let url = try picture(width: 1_000, height: 3_000, in: directory)
            let (width, height) = try size(of: try await ImageForAI.jpegData(forFileAt: url))
            #expect(height == ImageForAI.maxLongSide)
            #expect(abs(Double(width) - 683) <= 1)
        }
    }

    @Test func aSmallPictureIsNeverEnlarged() async throws {
        try await withTemporaryDirectory { directory in
            let url = try picture(width: 640, height: 400, in: directory)
            let (width, height) = try size(of: try await ImageForAI.jpegData(forFileAt: url))
            #expect(width == 640 && height == 400)
        }
    }

    @Test func aPictureAtTheLimitIsKeptAsItIs() async throws {
        try await withTemporaryDirectory { directory in
            let url = try picture(width: ImageForAI.maxLongSide, height: 100, in: directory)
            let (width, height) = try size(of: try await ImageForAI.jpegData(forFileAt: url))
            #expect(width == ImageForAI.maxLongSide && height == 100)
        }
    }

    @Test func theResultIsAJPEG() async throws {
        try await withTemporaryDirectory { directory in
            let jpeg = try await ImageForAI.jpegData(forFileAt: picture(width: 200, height: 100, in: directory))
            #expect(Array(jpeg.prefix(3)) == [0xFF, 0xD8, 0xFF])
            let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
            #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        }
    }

    @Test func otherFormatsAreRead() async throws {
        try await withTemporaryDirectory { directory in
            for type in [UTType.heic, .jpeg, .tiff] {
                let jpeg = try await ImageForAI.jpegData(forFileAt: picture(width: 120, height: 80, type: type, in: directory))
                #expect(try size(of: jpeg) == (120, 80))
            }
        }
    }

    @Test func transparencyIsLaidOnWhite() async throws {
        try await withTemporaryDirectory { directory in
            let jpeg = try await ImageForAI.jpegData(forFileAt: picture(width: 32, height: 32, opaque: false, in: directory))
            let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let context = try #require(CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
            #expect(pixel[0] > 240 && pixel[1] > 240 && pixel[2] > 240)
        }
    }

    @Test func aMissingFileIsUnreadable() async throws {
        await #expect(throws: ImageForAIError.unreadable) {
            try await ImageForAI.jpegData(forFileAt: URL(filePath: "/nonexistent/\(UUID().uuidString).png"))
        }
    }

    @Test func aFileThatIsNoPictureIsUnreadable() async throws {
        try await withTemporaryDirectory { directory in
            let url = directory.appending(path: "notes.png")
            try Data("not a picture".utf8).write(to: url)
            await #expect(throws: ImageForAIError.unreadable) { try await ImageForAI.jpegData(forFileAt: url) }
        }
    }
}
