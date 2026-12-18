// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import ImageIO
import SwiftUI

/// Small pictures of the screenshots, decoded off the main thread at the size they are shown and kept in memory.
@MainActor
enum ThumbnailCache {
    /// The longest side, in pixels, a thumbnail is decoded at: the width of a card's picture on a 2× display, and a little more.
    nonisolated static let maxPixelSize = 480

    private static let images: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.countLimit = 400
        return cache
    }()

    static func image(for url: URL) -> CGImage? {
        images.object(forKey: url as NSURL)
    }

    static func store(_ image: CGImage, for url: URL) {
        images.setObject(image, forKey: url as NSURL)
    }

    /// The thumbnail of the picture in the file, from memory when it was decoded before. Nil when the file cannot be read.
    static func load(_ url: URL) async -> CGImage? {
        if let cached = image(for: url) { return cached }
        guard let decoded = await decode(url) else { return nil }
        store(decoded, for: url)
        return decoded
    }

    @concurrent private static func decode(_ url: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ] as CFDictionary)
    }
}

/// A screenshot's picture at a fixed height with its aspect kept, rounded and with a hairline border. A missing file shows a symbol.
struct ScreenshotThumbnail: View {
    static let height: CGFloat = 120

    let url: URL
    /// The size of the picture in pixels, so the space is kept before the picture is decoded.
    let pixelSize: CGSize
    /// Called when the picture is clicked: it opens in the screenshot viewer.
    let preview: () -> Void
    @State private var image: CGImage?
    @State private var isMissing = false
    private let t = Strings()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: preview) { picture(in: shape) }
            .buttonStyle(.plain)
            .disabled(image == nil)
            .help(t("screenshots.view"))
            .pointerStyle(.zoomIn)
            .accessibilityHidden(true)
            .task(id: url) {
                image = ThumbnailCache.image(for: url)
                guard image == nil else { return }
                image = await ThumbnailCache.load(url)
                isMissing = image == nil
            }
    }

    private func picture(in shape: RoundedRectangle) -> some View {
        ZStack {
            Color.primary.opacity(0.06)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else if isMissing {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: width, height: Self.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
        .contentShape(shape)
    }

    /// The picture's width at `height`, kept between that of a tall window and an ultra-wide display.
    private var width: CGFloat {
        guard pixelSize.width > 0, pixelSize.height > 0 else { return Self.height * 16 / 10 }
        return min(max(Self.height * pixelSize.width / pixelSize.height, Self.height * 0.75), Self.height * 2.4)
    }
}
