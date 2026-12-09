// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import LeanMemoCore
import ScreenCaptureKit

public enum ScreenCaptureError: Error, Equatable, Sendable {
    case noDisplay
    case unreadable
}

/// Takes a screenshot with ScreenCaptureKit. The picture shows one whole display at its native resolution, without
/// the pointer and without any window of this app, so Lean Memo's own panels and popover never appear in it.
public struct ScreenCaptureKitCapturer: ScreenCapturing {
    public init() {}

    public var isPermitted: Bool { CGPreflightScreenCaptureAccess() }

    public func requestPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    public func capture(displayAt point: CGPoint) async throws -> CapturedScreen {
        let (display, filter, contentRect, scale) = try await target(displayAt: point)
        let configuration = SCStreamConfiguration()
        configuration.width = Int((contentRect.width * scale).rounded())
        configuration.height = Int((contentRect.height * scale).rounded())
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedScreen(
            image: image.colorSpace == nil ? image.copy(colorSpace: CGDisplayCopyColorSpace(display.displayID)) ?? image : image,
            displayName: await Self.name(of: display.displayID), displayID: display.displayID)
    }

    /// Asks for a picture a few times the size of the thumbnail, which the thumbnail then averages down.
    public func sample(displayAt point: CGPoint) async throws -> ScreenThumbnail {
        let (_, filter, _, _) = try await target(displayAt: point)
        let configuration = SCStreamConfiguration()
        configuration.width = ScreenThumbnail.width * Self.sampleScale
        configuration.height = ScreenThumbnail.height * Self.sampleScale
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        guard let thumbnail = ScreenThumbnail(image: image) else { throw ScreenCaptureError.unreadable }
        return thumbnail
    }

    private static let sampleScale = 2

    /// The display that contains `point`, or the main one, without any window of this app.
    private func target(displayAt point: CGPoint) async throws -> (display: SCDisplay, filter: SCContentFilter, contentRect: CGRect, scale: CGFloat) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.frame.contains(point) })
            ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
        else { throw ScreenCaptureError.noDisplay }
        let ownApplications = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: [])
        let info = SCShareableContent.info(for: filter)
        return (display, filter, info.contentRect, CGFloat(info.pointPixelScale))
    }

    @MainActor private static func name(of displayID: CGDirectDisplayID) -> String {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID }?
            .localizedName ?? "Display"
    }
}
