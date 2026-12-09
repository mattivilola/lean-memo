// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation

/// One picture of a whole display.
public struct CapturedScreen: Sendable {
    public var image: CGImage
    public var displayName: String
    public var displayID: UInt32

    public init(image: CGImage, displayName: String, displayID: UInt32) {
        self.image = image
        self.displayName = displayName
        self.displayID = displayID
    }
}

/// Takes pictures of the screen. The real implementation is in `LeanMemoCapture`; tests use a fake.
public protocol ScreenCapturing: Sendable {
    /// Whether the person has allowed Lean Memo to record the screen. Never shows a prompt.
    var isPermitted: Bool { get }
    /// Asks macOS for the Screen Recording permission. macOS prompts only the first time.
    func requestPermission()
    /// The display that contains `point`, in Core Graphics global coordinates (origin at the top left of the main
    /// display), at native resolution, without the pointer and without Lean Memo's own windows.
    func capture(displayAt point: CGPoint) async throws -> CapturedScreen
    /// A small greyscale picture of the same display, to tell whether the screen has changed. It is made at thumbnail size,
    /// never by taking a full picture and scaling it down.
    func sample(displayAt point: CGPoint) async throws -> ScreenThumbnail
}

/// Reads the text in a picture.
public protocol TextRecognizing: Sendable {
    func recognizeText(in image: CGImage) async throws -> String
}
