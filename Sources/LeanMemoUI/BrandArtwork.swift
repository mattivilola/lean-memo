// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// The menu-bar icon in the states the welcome guide shows, drawn for a dark menu bar.
public struct MenuBarIcons {
    /// A template image, tinted by the view.
    public var idle: Image
    /// A template image, tinted by the view.
    public var detected: Image
    public var recording: Image
    public var paused: Image
    public var muted: Image

    public init(idle: Image, detected: Image, recording: Image, paused: Image, muted: Image) {
        self.idle = idle
        self.detected = detected
        self.recording = recording
        self.paused = paused
        self.muted = muted
    }
}

/// The brand images the views show. The app supplies them from its bundle.
public struct BrandArtwork {
    public var appIcon: Image
    /// A template image, tinted by the view.
    public var symbol: Image
    public var menuBar: MenuBarIcons?

    public init(appIcon: Image, symbol: Image, menuBar: MenuBarIcons? = nil) {
        self.appIcon = appIcon
        self.symbol = symbol
        self.menuBar = menuBar
    }
}

extension EnvironmentValues {
    @Entry public var brandArtwork: BrandArtwork?
}
