// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import LeanMemoCore
import ScreenCaptureKit

public enum ScreenCaptureError: Error, Equatable, Sendable {
    case noDisplay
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
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.frame.contains(point) })
            ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
        else { throw ScreenCaptureError.noDisplay }
        let ownApplications = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: [])
        let info = SCShareableContent.info(for: filter)
        let configuration = SCStreamConfiguration()
        configuration.width = Int((info.contentRect.width * CGFloat(info.pointPixelScale)).rounded())
        configuration.height = Int((info.contentRect.height * CGFloat(info.pointPixelScale)).rounded())
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedScreen(
            image: image.colorSpace == nil ? image.copy(colorSpace: CGDisplayCopyColorSpace(display.displayID)) ?? image : image,
            displayName: await Self.name(of: display.displayID), displayID: display.displayID)
    }

    @MainActor private static func name(of displayID: CGDirectDisplayID) -> String {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID }?
            .localizedName ?? "Display"
    }
}
